/* LazDesk Wayland bridge: explicit desktop-portal consent + PipeWire.
 * No root, uinput, shell command, persisted restore token or hidden capture.
 * One consent session with up to four explicitly selected screens. Call close only after all caller threads stop.
 * Build against gio-2.0/gio-unix-2.0 and libpipewire-0.3 + SPA headers. */
#define _POSIX_C_SOURCE 200809L
#include <gio/gio.h>
#include <gio/gunixfdlist.h>
#include <pipewire/pipewire.h>
#include <spa/param/video/format-utils.h>
#include <spa/buffer/meta.h>
#include <spa/param/buffers.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <unistd.h>
#include "../common/kvm_rgb_scale.h"
#include "../common/kvm_capture_stats.h"
#define API __attribute__((visibility("default")))
#define BUS "org.freedesktop.portal.Desktop"
#define PATH "/org/freedesktop/portal/desktop"
#define SC "org.freedesktop.portal.ScreenCast"
#define RD "org.freedesktop.portal.RemoteDesktop"
#define REQUEST "org.freedesktop.portal.Request"
#define SESSION "org.freedesktop.portal.Session"

#define CURSOR_SIDE 256
typedef struct {
  uint32_t id, w,h,hx,hy,revision;
  int32_t x,y;
  gboolean known, visible;
  uint8_t pixels[CURSOR_SIDE * CURSOR_SIDE * 4];
} Cursor;
typedef struct Portal
{
  struct Portal *owner, *extra[3];
  unsigned count;
  int roi_x, roi_y, roi_w, roi_h, cursor_mode, fast_scaling;
  Cursor pending_cursor, cursor;
  int damage_count;
  uint64_t observations,converted,skipped;
  GDBusConnection *bus;
  GMainContext *context;
  GMainLoop *mainloop;
  GThread *bus_thread;
  char *session;
  guint closed_subscription;
  gint closed, enabled;
  gint stream_state;
  guint64 sequence, geometry_revision, delivered_geometry, native_time_ns;
  gint64 last_process_us;
  int (*cancelled)(void *);
  void *cancel_context;
  gboolean control;
  guint devices;
  uint32_t node;
  guint64 serial; // optional stable PipeWire object.serial from portal v6
  int logical_w, logical_h, fps;
  struct pw_thread_loop *loop;
  struct pw_context *pwcontext;
  struct pw_core *core;
  struct pw_stream *stream;
  struct pw_buffer *held; /* newest image waiting for its cadence slot */
  struct spa_source *hold_timer;
  struct spa_hook listener;
  struct spa_video_info_raw format;
  GMutex pixels_lock;
  uint8_t *rgb;
  size_t rgb_capacity;
  uint32_t width, height, source_w, source_h, crop_x, crop_y;
  gboolean have_frame, pw_started;
  char failure[256];
} Portal;

static Portal *root_of(Portal *p) { return p->owner ? p->owner : p; }
static int portal_closed(Portal *p) { return g_atomic_int_get(&root_of(p)->closed); }
static void revoke_portal(Portal *p) {
  Portal *r = root_of(p);
  g_atomic_int_set(&r->closed, 1);
  if (r->context) g_main_context_wakeup(r->context);
}
static Portal *stream_at(Portal *p, unsigned i) {
  return i == 0 ? p : p->extra[i-1];
}

typedef struct
{
  gboolean done;
  guint code;
  GVariant *results;
} Response;
static void error_text(char *dst, int cap, const char *text)
{
  if (dst && cap > 0)
    snprintf(dst, (size_t)cap, "%s", text ? text : "Portal error");
}
static void remember_error(Portal *p, const char *text)
{
  g_mutex_lock(&p->pixels_lock);
  error_text(p->failure, sizeof(p->failure), text);
  p->have_frame = FALSE;
  g_mutex_unlock(&p->pixels_lock);
}
static GVariant *empty_options(void)
{
  return g_variant_new_array(G_VARIANT_TYPE("{sv}"), NULL, 0);
}
static void response_cb(GDBusConnection *c, const gchar *sender, const gchar *path,
                        const gchar *iface, const gchar *signal, GVariant *parameters,
                        gpointer user)
{
  Response *r = user;
  (void)c;
  (void)sender;
  (void)path;
  (void)iface;
  (void)signal;
  if (r->done)
    return;
  g_variant_get(parameters, "(u@a{sv})", &r->code, &r->results);
  r->done = TRUE;
}
/* Subscribe BEFORE calling the method: a quick user response must not be lost. */
static GVariant *request(Portal *p, const char *iface, const char *method, const char *token,
                         GVariant *params, char *error, int cap)
{
  Response r = {FALSE, 2, NULL};
  GError *e = NULL;
  GVariant *reply;
  const char *actual = NULL;
  char *sender, *expected;
  guint sub;
  gint64 deadline;
  size_t i;
  sender = g_strdup(g_dbus_connection_get_unique_name(p->bus) + 1);
  for (i = 0; sender[i]; ++i)
    if (sender[i] == '.')
      sender[i] = '_';
  expected = g_strdup_printf(PATH "/request/%s/%s", sender, token);
  g_free(sender);
  sub = g_dbus_connection_signal_subscribe(p->bus, BUS, REQUEST, "Response", expected, NULL,
                                           G_DBUS_SIGNAL_FLAGS_NONE, response_cb, &r, NULL);
  reply =
    g_dbus_connection_call_sync(p->bus, BUS, PATH, iface, method, params, G_VARIANT_TYPE("(o)"),
                                G_DBUS_CALL_FLAGS_NONE, 15000, NULL, &e);
  if (!reply)
  {
    error_text(error, cap, e ? e->message : "Portal call failed");
    goto done;
  }
  g_variant_get(reply, "(&o)", &actual);
  if (strcmp(expected, actual))
  {
    /* Modern portal handle_token contract is required. No legacy guessing. */
    error_text(error, cap, "Portal ignored handle_token; unsupported backend");
    g_dbus_connection_call(p->bus, BUS, actual, REQUEST, "Close", NULL, NULL,
                           G_DBUS_CALL_FLAGS_NONE, 3000, NULL, NULL, NULL);
    goto done;
  }
  deadline = g_get_monotonic_time() + 120 * G_USEC_PER_SEC;
  while (!r.done && !portal_closed(p) &&
         !(p->cancelled && p->cancelled(p->cancel_context)) &&
         g_get_monotonic_time() < deadline)
  {
    while (g_main_context_iteration(p->context, FALSE))
    {
    }
    if (!r.done)
      g_usleep(10000);
  }
  if (!r.done)
  {
    g_dbus_connection_call(p->bus, BUS, expected, REQUEST, "Close", NULL, NULL,
                           G_DBUS_CALL_FLAGS_NONE, 3000, NULL, NULL, NULL);
    error_text(error, cap, "Portal consent timed out or session closed");
  }
  else if (r.code)
    error_text(error, cap,
               r.code == 1 ? "Local user cancelled sharing" : "Portal rejected sharing");
done:
  g_dbus_connection_signal_unsubscribe(p->bus, sub);
  if (reply)
    g_variant_unref(reply);
  if (e)
    g_error_free(e);
  g_free(expected);
  if (!r.done || r.code)
  {
    if (r.results)
      g_variant_unref(r.results);
    return NULL;
  }
  return r.results;
}
static void closed_cb(GDBusConnection *c, const gchar *sender, const gchar *path,
                      const gchar *iface, const gchar *signal, GVariant *params, gpointer user)
{
  Portal *p = user;
  (void)c;
  (void)sender;
  (void)path;
  (void)iface;
  (void)signal;
  (void)params;
  revoke_portal(p);
  remember_error(p, "Local portal session closed; restart requires new consent");
}
static gpointer bus_main(gpointer arg)
{
  Portal *p = arg;
  g_main_context_push_thread_default(p->context);
  while (!portal_closed(p))
    g_main_context_iteration(p->context, TRUE);
  g_main_context_pop_thread_default(p->context);
  return NULL;
}
static void release_held(Portal *p);
static void stream_state(void *arg, enum pw_stream_state old, enum pw_stream_state state,
                         const char *error)
{
  Portal *p = arg;
  (void)old;
  g_atomic_int_set(&p->stream_state, state);
  if (state == PW_STREAM_STATE_ERROR) {
    remember_error(p, error ? error : "PipeWire stream error");
    revoke_portal(p);
  }
  if (state == PW_STREAM_STATE_UNCONNECTED && old != PW_STREAM_STATE_UNCONNECTED)
  {
    revoke_portal(p);
    remember_error(p, "PipeWire stream disconnected");
    if (p->context) g_main_context_wakeup(p->context);
  }
  if (state == PW_STREAM_STATE_PAUSED)
  {
    release_held(p);
    g_mutex_lock(&p->pixels_lock);
    if (p->have_frame && g_atomic_int_get(&p->enabled)) ++p->geometry_revision;
    p->have_frame = FALSE;
    p->delivered_geometry = 0;
    g_mutex_unlock(&p->pixels_lock);
  }
}
static void stream_format(void *arg, uint32_t id, const struct spa_pod *param)
{
  Portal *p = arg;
  uint8_t buffer[1024];
  const struct spa_pod *params[5];
  unsigned nparams=4;
  struct spa_pod_builder b = SPA_POD_BUILDER_INIT(buffer, sizeof(buffer));
  if (id != SPA_PARAM_Format)
    return;
  release_held(p);
  if (!param)
    return;
  struct spa_video_info_raw previous = p->format;
  memset(&p->format, 0, sizeof(p->format));
  if (spa_format_video_raw_parse(param, &p->format) < 0 ||
      !kvm_dimensions(p->format.size.width, p->format.size.height) ||
      !(p->format.format == SPA_VIDEO_FORMAT_BGRA || p->format.format == SPA_VIDEO_FORMAT_BGRx ||
        p->format.format == SPA_VIDEO_FORMAT_RGBA || p->format.format == SPA_VIDEO_FORMAT_RGBx))
  {
    revoke_portal(p);
    remember_error(p, "Unsupported PipeWire format/geometry");
    memset(&p->format, 0, sizeof(p->format));
    return;
  }
  g_mutex_lock(&p->pixels_lock);
  if (previous.format != p->format.format ||
      previous.size.width != p->format.size.width ||
      previous.size.height != p->format.size.height)
  {
    p->have_frame = FALSE;
    p->delivered_geometry = 0;
    ++p->geometry_revision;
    memset(&p->pending_cursor,0,sizeof(p->pending_cursor));
    memset(&p->cursor,0,sizeof(p->cursor));
  }
  g_mutex_unlock(&p->pixels_lock);
  params[0] = spa_pod_builder_add_object(
    &b, SPA_TYPE_OBJECT_ParamBuffers, SPA_PARAM_Buffers, SPA_PARAM_BUFFERS_dataType,
    SPA_POD_CHOICE_FLAGS_Int((1 << SPA_DATA_MemPtr) | (1 << SPA_DATA_MemFd)));
  params[1] =
    spa_pod_builder_add_object(&b, SPA_TYPE_OBJECT_ParamMeta, SPA_PARAM_Meta, SPA_PARAM_META_type,
                               SPA_POD_Id(SPA_META_VideoCrop), SPA_PARAM_META_size,
                               SPA_POD_Int(sizeof(struct spa_meta_region)));
  params[2] =
    spa_pod_builder_add_object(&b, SPA_TYPE_OBJECT_ParamMeta, SPA_PARAM_Meta, SPA_PARAM_META_type,
                               SPA_POD_Id(SPA_META_Header), SPA_PARAM_META_size,
                               SPA_POD_Int(sizeof(struct spa_meta_header)));
  params[3]=spa_pod_builder_add_object(&b,SPA_TYPE_OBJECT_ParamMeta,SPA_PARAM_Meta,
    SPA_PARAM_META_type,SPA_POD_Id(SPA_META_VideoDamage),
    SPA_PARAM_META_size,SPA_POD_Int(128*sizeof(struct spa_meta_region)));
  if (p->cursor_mode==4) {
    params[nparams++]=spa_pod_builder_add_object(&b,SPA_TYPE_OBJECT_ParamMeta,SPA_PARAM_Meta,
      SPA_PARAM_META_type,SPA_POD_Id(SPA_META_Cursor),SPA_PARAM_META_size,
      SPA_POD_Int(sizeof(struct spa_meta_cursor)+sizeof(struct spa_meta_bitmap)+CURSOR_SIDE*CURSOR_SIDE*4));
  }
  pw_stream_update_params(p->stream,params,nparams);
}
/* Cursor metadata is incremental: process even buffers discarded by the video
 * cadence limiter. All lengths are validated before reading compositor memory. */
static void read_cursor(Portal *p, struct spa_buffer *buf) {
  if (p->cursor_mode!=4 || !buf) return;
  struct spa_meta *m=spa_buffer_find_meta(buf,SPA_META_Cursor);
  if (!m || !m->data || m->size<sizeof(struct spa_meta_cursor)) return;
  struct spa_meta_cursor c;
  memcpy(&c,m->data,sizeof(c));
  if (!c.id) return;
  Cursor *q=&p->pending_cursor;
  if (q->id!=c.id) { q->known=FALSE; q->visible=FALSE; q->w=q->h=0; }
  q->id=c.id; q->x=c.position.x; q->y=c.position.y;
  if (!c.bitmap_offset) return;
  q->known=FALSE; q->visible=FALSE; q->w=q->h=0;
  if (c.bitmap_offset<sizeof(c) || c.bitmap_offset>m->size ||
      m->size-c.bitmap_offset<sizeof(struct spa_meta_bitmap)) return;
  struct spa_meta_bitmap b;
  const uint8_t *base=(const uint8_t*)m->data+c.bitmap_offset;
  memcpy(&b,base,sizeof(b));
  if (!b.format) return;
  if (!b.offset) { q->known=TRUE; return; }
  if ((b.format!=SPA_VIDEO_FORMAT_BGRA && b.format!=SPA_VIDEO_FORMAT_RGBA) ||
      !b.size.width || !b.size.height || b.size.width>CURSOR_SIDE || b.size.height>CURSOR_SIDE ||
      b.stride<(int32_t)(b.size.width*4) || b.offset<sizeof(b) ||
      b.offset>m->size-c.bitmap_offset ||
      (uint64_t)(b.size.height-1)*b.stride+(uint64_t)b.size.width*4>
        m->size-c.bitmap_offset-b.offset ||
      c.hotspot.x<0 || c.hotspot.y<0 || (uint32_t)c.hotspot.x>=b.size.width ||
      (uint32_t)c.hotspot.y>=b.size.height) return;
  q->w=b.size.width; q->h=b.size.height; q->hx=c.hotspot.x; q->hy=c.hotspot.y;
  for (uint32_t y=0;y<q->h;++y) for (uint32_t x=0;x<q->w;++x) {
    const uint8_t *src=base+b.offset+(size_t)y*b.stride+(size_t)x*4;
    uint8_t *dst=q->pixels+((size_t)y*q->w+x)*4;
    dst[3]=src[3];
    /* Producers commonly supply premultiplied BGRA. Clamp invalid components
       rather than allowing a malformed alpha pixel to become an XOR marker. */
    dst[0]=MIN(src[b.format==SPA_VIDEO_FORMAT_RGBA?2:0],src[3]);
    dst[1]=MIN(src[1],src[3]);
    dst[2]=MIN(src[b.format==SPA_VIDEO_FORMAT_RGBA?0:2],src[3]);
  }
  if (++q->revision==0) ++q->revision;
  q->known=TRUE; q->visible=TRUE;
}
static int damage_count(struct spa_buffer *buf,uint32_t sw,uint32_t sh) {
  struct spa_meta *m=spa_buffer_find_meta(buf,SPA_META_VideoDamage);
  if (!m || !m->data || m->size<sizeof(struct spa_meta_region) ||
      m->size%sizeof(struct spa_meta_region)) return -1;
  unsigned n=m->size/sizeof(struct spa_meta_region);
  if (n>128) return -1;
  for (unsigned i=0;i<n;++i) {
    struct spa_meta_region d;
    memcpy(&d,(const uint8_t*)m->data+i*sizeof(d),sizeof(d));
    if (!d.region.size.width || !d.region.size.height) return (int)i;
    if (d.region.position.x<0 || d.region.position.y<0 ||
        (uint64_t)d.region.position.x+d.region.size.width>sw ||
        (uint64_t)d.region.position.y+d.region.size.height>sh) return -1;
  }
  return (int)n; /* advisory only: never assume the compositor reports all damage */
}
static gboolean buffer_corrupted(struct spa_buffer *buf)
{
  struct spa_meta_header *header =
    spa_buffer_find_meta_data(buf, SPA_META_Header, sizeof(*header));
  return header && (header->flags & SPA_META_HEADER_FLAG_CORRUPTED);
}
static gboolean buffer_has_pixels(struct pw_buffer *b)
{
  struct spa_buffer *buf = b->buffer;
  const struct spa_data *plane;
  if (!buf || buf->n_datas != 1 || buffer_corrupted(buf))
    return FALSE;
  plane = &buf->datas[0];
  return plane->data && plane->chunk && plane->chunk->size != 0 &&
         plane->chunk->offset <= plane->maxsize &&
         plane->chunk->size <= plane->maxsize - plane->chunk->offset;
}
/* The held buffer is only touched on the PipeWire loop thread or with the
 * loop locked. Buffer removal, renegotiation and pause must drop it. */
static void release_held(Portal *p)
{
  struct pw_buffer *held = p->held;
  p->held = NULL;
  if (held)
    pw_stream_queue_buffer(p->stream, held);
}
static void stream_remove_buffer(void *arg, struct pw_buffer *buffer)
{
  Portal *p = arg;
  if (p->held == buffer)
    p->held = NULL;
}
/* Keep the newest image until the cadence allows it. Producers send nothing
 * while the desktop is idle, so discarding it could leave stale pixels. */
static gboolean hold_buffer(Portal *p, struct pw_buffer *buffer, gint64 delay_us)
{
  struct timespec due = {.tv_sec = delay_us / G_USEC_PER_SEC,
                         .tv_nsec = (delay_us % G_USEC_PER_SEC) * 1000};
  if (!p->hold_timer ||
      pw_loop_update_timer(pw_thread_loop_get_loop(root_of(p)->loop), p->hold_timer, &due, NULL,
                           false) < 0)
    return FALSE;
  p->held = buffer;
  return TRUE;
}
/* Takes ownership of last: it is either requeued or held. */
static void process_pixels(Portal *p, struct pw_buffer *last)
{
  struct spa_buffer *buf = last->buffer;
  struct spa_data *plane = &buf->datas[0];
  struct spa_meta_region *crop;
  struct spa_meta_header *header =
    spa_buffer_find_meta_data(buf, SPA_META_Header, sizeof(*header));
  uint32_t sw = p->format.size.width, sh = p->format.size.height, cx = 0, cy = 0, cw = sw, ch = sh;
  int rgb_order;
  size_t required;
  int32_t stride;
  if (portal_closed(p) || !g_atomic_int_get(&p->enabled) || !kvm_dimensions(sw, sh))
    goto done;
  crop = spa_buffer_find_meta_data(buf, SPA_META_VideoCrop, sizeof(*crop));
  if (crop && crop->region.size.width && crop->region.size.height)
  {
    if (crop->region.position.x < 0 || crop->region.position.y < 0)
      goto done;
    cx = (uint32_t)crop->region.position.x;
    cy = (uint32_t)crop->region.position.y;
    cw = crop->region.size.width;
    ch = crop->region.size.height;
  }
  if (!kvm_dimensions(cw, ch) || cx > sw || cy > sh || cw > sw - cx || ch > sh - cy)
    goto done;
  if (p->roi_w) {
    uint32_t rx,ry,rw,rh;
    if (!kvm_logical_roi(p->logical_w,p->logical_h,cw,ch,p->roi_x,p->roi_y,
                         p->roi_w,p->roi_h,&rx,&ry,&rw,&rh)) {
      remember_error(p,"Configured ROI no longer fits the consented surface");
      revoke_portal(p);
      goto done;
    }
    cx += rx; cy += ry; cw = rw; ch = rh;
  }
  stride = plane->chunk->stride;
  if (stride <= 0 || (uint64_t)(sh - 1) * (uint32_t)stride + (uint64_t)sw * 4 > plane->chunk->size)
    goto done;
  rgb_order =
    (p->format.format == SPA_VIDEO_FORMAT_RGBA || p->format.format == SPA_VIDEO_FORMAT_RGBx);
  required = (size_t)cw * ch * 3;
  g_mutex_lock(&p->pixels_lock);
  if (portal_closed(p) || !g_atomic_int_get(&p->enabled))
  {
    g_mutex_unlock(&p->pixels_lock);
    goto done;
  }
  /* A live cadence ceiling avoids unnecessary conversion. PipeWire may
   * continue delivering buffers at its negotiated/native production rate. */
  const gint64 now_us = g_get_monotonic_time();
  const gboolean changed_geometry = p->source_w != sw || p->source_h != sh ||
    p->crop_x != cx || p->crop_y != cy || p->width != cw || p->height != ch;
  const gint64 wait_us = p->last_process_us + G_USEC_PER_SEC / p->fps - now_us;
  if (p->have_frame && !changed_geometry && p->last_process_us && wait_us > 0 &&
      hold_buffer(p, last, wait_us))
  {
    g_mutex_unlock(&p->pixels_lock);
    return;
  }
  if (required > p->rgb_capacity)
  {
    uint8_t *new_rgb = g_try_realloc(p->rgb, required);
    if (!new_rgb)
    {
      g_mutex_unlock(&p->pixels_lock);
      goto done;
    }
    p->rgb = new_rgb;
    p->rgb_capacity = required;
  }
  if (kvm_pixels_rgb(plane->data, plane->maxsize, plane->chunk->offset, stride, sw, sh, cx, cy, cw,
                     ch, 0, rgb_order, p->rgb, p->rgb_capacity, cw, ch))
  {
    if (changed_geometry)
    {
      ++p->geometry_revision;
      p->delivered_geometry = 0;
    }
    ++p->sequence; ++p->converted;
    p->last_process_us = now_us;
    /* SPA header PTS belongs to the PipeWire producer clock; zero is unknown.
       Never replace a native timestamp with the time of a later polling read. */
    p->native_time_ns = header && header->pts > 0 ? (guint64)header->pts : 0;
    p->source_w = sw;
    p->source_h = sh;
    p->crop_x = cx;
    p->crop_y = cy;
    p->width = cw;
    p->height = ch;
    p->have_frame = TRUE;
    if (p->cursor_mode==4) p->cursor=p->pending_cursor;
    p->damage_count=damage_count(buf,sw,sh);
    p->failure[0] = 0;
  }
  g_mutex_unlock(&p->pixels_lock);
done:
  pw_stream_queue_buffer(p->stream, last);
}
static void hold_expired(void *arg, uint64_t expirations)
{
  Portal *p = arg;
  struct pw_buffer *held = p->held;
  (void)expirations;
  p->held = NULL;
  if (held)
    process_pixels(p, held);
}
static void stream_process(void *arg)
{
  Portal *p = arg;
  struct pw_buffer *newest = p->held, *next;
  uint64_t drained = 0, superseded = 0;
  p->held = NULL;
  while ((next = pw_stream_dequeue_buffer(p->stream)))
  {
    struct spa_buffer *buf = next->buffer;
    const gboolean active = !portal_closed(p) && g_atomic_int_get(&p->enabled);
    ++drained;
    if (active)
      read_cursor(p, buf);
    if (buffer_has_pixels(next))
    {
      if (newest)
      {
        pw_stream_queue_buffer(p->stream, newest);
        ++superseded;
      }
      newest = next;
      continue;
    }
    /* Cursor-only update: never let it replace a pending image. */
    if (active && p->cursor_mode == 4 && buf && buf->n_datas == 1 && buf->datas[0].chunk &&
        buf->datas[0].chunk->size == 0 && !buffer_corrupted(buf))
    {
      struct spa_meta_header *header =
        spa_buffer_find_meta_data(buf, SPA_META_Header, sizeof(*header));
      g_mutex_lock(&p->pixels_lock);
      if (p->have_frame)
      {
        p->cursor = p->pending_cursor;
        ++p->sequence;
        p->damage_count = -1;
        p->native_time_ns = header && header->pts > 0 ? (guint64)header->pts : 0;
      }
      g_mutex_unlock(&p->pixels_lock);
    }
    pw_stream_queue_buffer(p->stream, next);
  }
  if (drained && !portal_closed(p) && g_atomic_int_get(&p->enabled))
  {
    g_mutex_lock(&p->pixels_lock);
    p->observations += drained;
    p->skipped += superseded;
    g_mutex_unlock(&p->pixels_lock);
  }
  if (newest)
    process_pixels(p, newest);
}
static const struct pw_stream_events stream_events = {
  PW_VERSION_STREAM_EVENTS, .state_changed = stream_state, .param_changed = stream_format,
  .remove_buffer = stream_remove_buffer, .process = stream_process};
API void kvm_portal_close(void *handle)
{
  Portal *p = handle;
  if (!p || p->owner)
    return;
  revoke_portal(p);
  if (p->loop && p->pw_started)
    pw_thread_loop_stop(p->loop);
  for (unsigned i=0; i<p->count; ++i) {
    Portal *q=stream_at(p,i);
    if (q && q->stream) pw_stream_destroy(q->stream);
    if (q) q->held = NULL;
    if (q && q->hold_timer)
      pw_loop_destroy_source(pw_thread_loop_get_loop(p->loop), q->hold_timer);
  }
  if (p->core)
    pw_core_disconnect(p->core);
  if (p->pwcontext)
    pw_context_destroy(p->pwcontext);
  if (p->loop)
    pw_thread_loop_destroy(p->loop);
  if (p->bus && p->session)
  {
    GVariant *r = g_dbus_connection_call_sync(p->bus, BUS, p->session, SESSION, "Close", NULL, NULL,
                                              G_DBUS_CALL_FLAGS_NONE, 3000, NULL, NULL);
    if (r)
      g_variant_unref(r);
  }
  if (p->closed_subscription)
    g_dbus_connection_signal_unsubscribe(p->bus, p->closed_subscription);
  if (p->context)
    g_main_context_wakeup(p->context);
  if (p->bus_thread)
    g_thread_join(p->bus_thread);
  if (p->mainloop)
    g_main_loop_unref(p->mainloop);
  if (p->bus)
    g_object_unref(p->bus);
  if (p->context)
    g_main_context_unref(p->context);
  for (unsigned i=1;i<p->count;++i) {
    Portal *q=stream_at(p,i);
    if (q) { g_mutex_clear(&q->pixels_lock); g_free(q->rgb); g_free(q); }
  }
  g_mutex_clear(&p->pixels_lock);
  g_free(p->rgb);
  g_free(p->session);
  g_free(p);
}
static int connect_stream(Portal *p, struct pw_core *core) {
  struct pw_properties *stream_props;
  char target[32];
  uint8_t podbuf[1024];
  struct spa_pod_builder b = SPA_POD_BUILDER_INIT(podbuf, sizeof(podbuf));
  const struct spa_pod *params[1];
  p->core=core;
  stream_props = pw_properties_new(PW_KEY_MEDIA_TYPE, "Video", PW_KEY_MEDIA_CATEGORY, "Capture",
                                   PW_KEY_MEDIA_ROLE, "Screen", NULL);
  if (!stream_props)
    return 0;
  if (p->serial)
  {
    // Portal v6: node IDs can be reused after hotplug; prefer stable serial.
    snprintf(target, sizeof(target), "%" G_GUINT64_FORMAT, p->serial);
    if (pw_properties_set(stream_props, PW_KEY_TARGET_OBJECT, target) < 0)
    {
      pw_properties_free(stream_props);
      return 0;
    }
  }
  p->stream = pw_stream_new(p->core, "LazDesk shared desktop", stream_props);
  if (!p->stream)
    return 0;
  p->hold_timer =
    pw_loop_add_timer(pw_thread_loop_get_loop(root_of(p)->loop), hold_expired, p);
  if (!p->hold_timer)
    return 0;
  pw_stream_add_listener(p->stream, &p->listener, &stream_events, p);
  params[0] = spa_pod_builder_add_object(
    &b, SPA_TYPE_OBJECT_Format, SPA_PARAM_EnumFormat, SPA_FORMAT_mediaType,
    SPA_POD_Id(SPA_MEDIA_TYPE_video), SPA_FORMAT_mediaSubtype, SPA_POD_Id(SPA_MEDIA_SUBTYPE_raw),
    SPA_FORMAT_VIDEO_format,
    SPA_POD_CHOICE_ENUM_Id(4, SPA_VIDEO_FORMAT_BGRx, SPA_VIDEO_FORMAT_BGRA, SPA_VIDEO_FORMAT_RGBx,
                           SPA_VIDEO_FORMAT_RGBA),
    SPA_FORMAT_VIDEO_size,
    SPA_POD_CHOICE_RANGE_Rectangle(&SPA_RECTANGLE(1920, 1080), &SPA_RECTANGLE(1, 1),
                                   &SPA_RECTANGLE(32768, 32768)),
    SPA_FORMAT_VIDEO_framerate,
    SPA_POD_CHOICE_RANGE_Fraction(&SPA_FRACTION(p->fps, 1), &SPA_FRACTION(0, 1),
                                  &SPA_FRACTION(60, 1)));
  if (pw_stream_connect(p->stream, PW_DIRECTION_INPUT, p->serial ? PW_ID_ANY : p->node,
                        PW_STREAM_FLAG_AUTOCONNECT | PW_STREAM_FLAG_MAP_BUFFERS, params, 1) < 0)
    return 0;
  return 1;
}
API int kvm_portal_open_configured(int control, int fps, void **out, char *error, int cap,
  int (*cancelled)(void *), void *cancel_context, int multiple, int cursor_mode,
  int rx,int ry,int rw,int rh,int fast_scaling)
{
  Portal *p;
  GVariantBuilder opts;
  GVariant *r = NULL, *streams = NULL, *props = NULL, *reply = NULL;
  GError *e = NULL;
  GUnixFDList *fds = NULL;
  int fd = -1, fd_index;
  const char *session = NULL;
  char token[80];
  unsigned seq = 0;
  const char *iface = control ? RD : SC;
  gboolean pushed = FALSE;
  if (!out || fps < 1 || fps > 60 || (cursor_mode != 1 && cursor_mode != 2 && cursor_mode != 4) ||
      (control && (multiple || rw || rh)) || (multiple && (rw || rh || cursor_mode==4)) ||
      rx<0 || ry<0 || rw<0 || rh<0 || (!rw != !rh) || (!rw && (rx || ry)))
    return -1;
  *out = NULL;
  if (error && cap > 0)
    error[0] = 0;
  p = g_new0(Portal, 1);
  p->count=1; p->fast_scaling=fast_scaling; p->cursor_mode=cursor_mode; p->damage_count=-1;
  p->roi_x=rx; p->roi_y=ry; p->roi_w=rw; p->roi_h=rh;
  p->control = control != 0;
  p->fps = fps;
  p->cancelled = cancelled;
  p->cancel_context = cancel_context;
  p->geometry_revision = 1;
  g_atomic_int_set(&p->enabled, 1);
  g_mutex_init(&p->pixels_lock);
  p->context = g_main_context_new();
  g_main_context_push_thread_default(p->context);
  pushed = TRUE;
  p->bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &e);
  if (!p->bus)
    goto fail;
#define TOKEN()                                                                                    \
  snprintf(token, sizeof(token), "lazdesk_%u_%u_%u", (unsigned)getpid(), g_random_int(), ++seq)
#define OPTS()                                                                                     \
  g_variant_builder_init(&opts, G_VARIANT_TYPE_VARDICT);                                           \
  TOKEN();                                                                                         \
  g_variant_builder_add(&opts, "{sv}", "handle_token", g_variant_new_string(token))
  OPTS();
  g_variant_builder_add(&opts, "{sv}", "session_handle_token", g_variant_new_string(token));
  r = request(p, iface, "CreateSession", token, g_variant_new("(a{sv})", &opts), error, cap);
  if (!r || !g_variant_lookup(r, "session_handle", "&s", &session))
    goto fail;
  p->session = g_strdup(session);
  g_variant_unref(r);
  r = NULL;
  p->closed_subscription = g_dbus_connection_signal_subscribe(
    p->bus, BUS, SESSION, "Closed", p->session, NULL, G_DBUS_SIGNAL_FLAGS_NONE, closed_cb, p, NULL);
  if (control)
  {
    OPTS();
    g_variant_builder_add(&opts, "{sv}", "types", g_variant_new_uint32(3));
    r = request(p, RD, "SelectDevices", token, g_variant_new("(oa{sv})", p->session, &opts), error,
                cap);
    if (!r)
      goto fail;
    g_variant_unref(r);
    r = NULL;
  }
  /* Require the requested mode; never silently embed a hidden cursor. */
  OPTS();
  g_variant_builder_add(&opts, "{sv}", "types", g_variant_new_uint32(1));
  g_variant_builder_add(&opts, "{sv}", "multiple", g_variant_new_boolean(multiple != 0));
  g_variant_builder_add(&opts, "{sv}", "cursor_mode", g_variant_new_uint32(cursor_mode));
  r = request(p, SC, "SelectSources", token, g_variant_new("(oa{sv})", p->session, &opts), error,
              cap);
  if (!r)
    goto fail;
  g_variant_unref(r);
  r = NULL;
  OPTS();
  r = request(p, iface, "Start", token, g_variant_new("(osa{sv})", p->session, "", &opts), error,
              cap);
  if (!r)
    goto fail;
  if (control && (!g_variant_lookup(r, "devices", "u", &p->devices) || (p->devices & 3) != 3))
  {
    error_text(error, cap, "Local user did not grant both keyboard and pointer control");
    goto fail;
  }
  streams = g_variant_lookup_value(r, "streams", G_VARIANT_TYPE("a(ua{sv})"));
  if (!streams || g_variant_n_children(streams)<1 || g_variant_n_children(streams)>4 ||
       (!multiple && g_variant_n_children(streams)!=1)) {
    error_text(error,cap,"Portal returned an unsupported number of selected monitors");
    goto fail;
  }
  for (unsigned i=0;i<g_variant_n_children(streams);++i) {
    Portal *q=p;
    if (i) {
      q=g_new0(Portal,1);
      q->owner=p; q->fast_scaling=fast_scaling; q->cursor_mode=cursor_mode; q->damage_count=-1; q->context=p->context; q->fps=fps; q->geometry_revision=1;
      g_mutex_init(&q->pixels_lock); g_atomic_int_set(&q->enabled,1);
      p->extra[i-1]=q; p->count=i+1;
    }
    g_variant_get_child(streams,i,"(u@a{sv})",&q->node,&props);
    g_variant_lookup(props,"size","(ii)",&q->logical_w,&q->logical_h);
    g_variant_lookup(props,"pipewire-serial","t",&q->serial);
    if ((control || rw) && (q->logical_w<=0 || q->logical_h<=0 ||
        (rw && ((int64_t)rx+rw>q->logical_w || (int64_t)ry+rh>q->logical_h)))) {
      error_text(error,cap,"Portal logical geometry does not authorize the configured area");
      goto fail;
    }
    for (unsigned j=0;j<i;++j)
      if (stream_at(p,j)->node==q->node) {
        error_text(error,cap,"Duplicate portal stream"); goto fail;
      }
    g_variant_unref(props); props=NULL;
  }
  g_variant_unref(streams);
  streams = NULL;
  g_variant_unref(r);
  r = NULL;
  reply = g_dbus_connection_call_with_unix_fd_list_sync(
    p->bus, BUS, PATH, SC, "OpenPipeWireRemote",
    g_variant_new("(o@a{sv})", p->session, empty_options()), G_VARIANT_TYPE("(h)"),
    G_DBUS_CALL_FLAGS_NONE, 15000, NULL, &fds, NULL, &e);
  if (!reply || !fds)
    goto fail;
  g_variant_get(reply, "(h)", &fd_index);
  fd = g_unix_fd_list_get(fds, fd_index, &e);
  g_variant_unref(reply);
  reply = NULL;
  g_object_unref(fds);
  fds = NULL;
  if (fd < 0)
    goto fail;
  pw_init(NULL, NULL);
  p->loop = pw_thread_loop_new("lazdesk-pipewire", NULL);
  if (!p->loop)
    goto fail;
  p->pwcontext = pw_context_new(pw_thread_loop_get_loop(p->loop), NULL, 0);
  if (!p->pwcontext)
    goto fail;
  p->core = pw_context_connect_fd(p->pwcontext, fd, NULL, 0);
  fd = -1;
  if (!p->core)
    goto fail;
  for (unsigned i=0;i<p->count;++i)
    if (!connect_stream(stream_at(p,i),p->core)) goto fail;
  if (pw_thread_loop_start(p->loop) < 0)
    goto fail;
  p->pw_started = TRUE;
  p->mainloop = g_main_loop_new(p->context, FALSE);
  g_main_context_pop_thread_default(p->context);
  pushed = FALSE;
  p->bus_thread = g_thread_new("lazdesk-portal", bus_main, p);
  if (cancelled && cancelled(cancel_context))
    goto fail;
  p->cancelled = NULL;
  p->cancel_context = NULL;
  *out = p;
  return 0;
fail:
  if (e)
  {
    error_text(error, cap, e->message);
    g_error_free(e);
  }
  else if (error && cap > 0 && !error[0])
    error_text(error, cap, "Portal/PipeWire initialization failed");
  if (props)
    g_variant_unref(props);
  if (streams)
    g_variant_unref(streams);
  if (r)
    g_variant_unref(r);
  if (reply)
    g_variant_unref(reply);
  if (fds)
    g_object_unref(fds);
  if (fd >= 0)
    close(fd);
  if (pushed)
    g_main_context_pop_thread_default(p->context);
  kvm_portal_close(p);
  return -1;
#undef TOKEN
#undef OPTS
}
API int kvm_portal_open_cancelable(int control,int fps,void **out,char *error,int cap,
  int (*cancelled)(void *),void *cancel_context) {
  return kvm_portal_open_configured(control,fps,out,error,cap,cancelled,cancel_context,0,2,0,0,0,0,0);
}
API int kvm_portal_stream_count(void *handle) {
  Portal *p=handle; return p && !p->owner && !portal_closed(p) ? (int)p->count : 0;
}
API void *kvm_portal_stream_at(void *handle,int index) {
  Portal *p=handle;
  return p && !p->owner && !portal_closed(p) && index>=0 && (unsigned)index<p->count ?
    stream_at(p,(unsigned)index) : NULL;
}
API int kvm_portal_open(int control, int fps, void **out, char *error, int cap)
{
  return kvm_portal_open_cancelable(control, fps, out, error, cap, NULL, NULL);
}

/* Read latest image scaled to requested bounds; keeps source mailbox bounded.
 * 1=image, 0=not ready, -1=revoked or failed. Size always returned on success. */
API int kvm_portal_read_sample(void *handle, uint8_t *dst, size_t capacity, int maxw, int maxh,
                               int *width, int *height, char *error, int cap,
                               uint64_t seen, uint64_t *seq, uint64_t *geometry, uint64_t *time_ns)
{
  Portal *p = handle;
  uint32_t w, h, x, y;
  double scale;
  if (!p || !width || !height || !seq || !geometry || !time_ns || maxw < 1 || maxh < 1)
    return -1;
  if (portal_closed(p))
  {
    error_text(error, cap, "Portal session revoked");
    return -4;
  }
  g_mutex_lock(&p->pixels_lock);
  if (portal_closed(p))
  {
    g_mutex_unlock(&p->pixels_lock);
    return -4;
  }
  if (!p->have_frame)
  {
    int result = p->failure[0] ? -1 : 0;
    if (!result && p->sequence && g_atomic_int_get(&p->enabled) &&
        g_atomic_int_get(&p->stream_state) == PW_STREAM_STATE_PAUSED)
      result = -3;
    if (result < 0)
      error_text(error, cap, p->failure);
    g_mutex_unlock(&p->pixels_lock);
    return result;
  }
  scale = 1.0;
  if ((double)maxw / p->width < scale)
    scale = (double)maxw / p->width;
  if ((double)maxh / p->height < scale)
    scale = (double)maxh / p->height;
  w = (uint32_t)(p->width * scale);
  h = (uint32_t)(p->height * scale);
  if (!w)
    w = 1;
  if (!h)
    h = 1;
  if (!kvm_dimensions(w, h))
  {
    error_text(error, cap, "PipeWire frame exceeds LazDesk pixel safety limit");
    g_mutex_unlock(&p->pixels_lock);
    return -1;
  }
  *width = (int)w;
  *height = (int)h;
  *seq = p->sequence;
  *geometry = p->geometry_revision;
  *time_ns = p->native_time_ns;
  if (seen && seen == p->sequence)
  {
    g_mutex_unlock(&p->pixels_lock);
    return 2;
  }
  if (!dst || (uint64_t)w * h * 3 > capacity)
  {
    /* Request only the real output buffer, not maxw*maxh. */
    g_mutex_unlock(&p->pixels_lock);
    return -2;
  }
  if (w == p->width && h == p->height)
    memcpy(dst, p->rgb, (size_t)w*h*3);
  else if (!p->fast_scaling) {
    if (!kvm_rgb_bilinear_rgb24(p->rgb,p->rgb_capacity,p->width,p->height,dst,capacity,w,h)) {
      g_mutex_unlock(&p->pixels_lock); return -1;
    }
  }
  else
  for (y = 0; y < h; y++)
    for (x = 0; x < w; x++)
    {
      size_t src =
        ((size_t)((uint64_t)y * p->height / h) * p->width + (size_t)((uint64_t)x * p->width / w)) *
        3;
      memcpy(dst + ((size_t)y * w + x) * 3, p->rgb + src, 3);
    }
  *width = (int)w;
  *height = (int)h;
  p->delivered_geometry = p->geometry_revision;
  if (portal_closed(p))
  {
    p->delivered_geometry = 0;
    g_mutex_unlock(&p->pixels_lock);
    return -4;
  }
  g_mutex_unlock(&p->pixels_lock);
  return 1;
}
API int kvm_portal_read(void *handle, uint8_t *dst, size_t capacity, int maxw, int maxh,
                        int *width, int *height, char *error, int cap)
{
  uint64_t seq, geometry, time_ns;
  int result = kvm_portal_read_sample(handle,dst,capacity,maxw,maxh,width,height,error,cap,
                                      0,&seq,&geometry,&time_ns);
  return result < -2 ? -1 : result;
}

API int kvm_portal_stats(void *handle, KvmCaptureSourceMetrics *out,int cap) {
  Portal *p=handle;
  if (!p || p->owner || !out || cap<(int)p->count || portal_closed(p)) return -1;
  for (unsigned i=0;i<p->count;++i) {
    Portal *q=stream_at(p,i);
    g_mutex_lock(&q->pixels_lock);
    out[i]=(KvmCaptureSourceMetrics){.id=i+1,.width=q->width,.height=q->height,
      .observations=q->observations,.converted=q->converted,.skipped=q->skipped,
      .time_ns=q->native_time_ns,.flags=1};
    g_mutex_unlock(&q->pixels_lock);
  }
  return portal_closed(p)?-1:(int)p->count;
}
API int kvm_portal_damage_count(void *handle,uint64_t seq) {
  Portal *p=handle; if (!p || portal_closed(p)) return -1;
  g_mutex_lock(&p->pixels_lock);
  int result=p->have_frame && p->sequence==seq ? p->damage_count:-1;
  g_mutex_unlock(&p->pixels_lock);
  return result;
}
/* Returns 1=visible, 0=known hidden, -1=unknown or mismatched sample.
   Coordinates are normalized to the exact selected/cropped frame. */
API int kvm_portal_cursor(void *handle,uint64_t seq,int outw,int outh,
  uint16_t *nx,uint16_t *ny,uint16_t *w,uint16_t *h,uint16_t *hx,uint16_t *hy,
  uint32_t *rev,uint8_t *pixels,size_t cap) {
  Portal *p=handle; int result=-1;
  if (!p || portal_closed(p) || p->cursor_mode!=4 || outw<1 || outh<1 ||
      !nx || !ny || !w || !h || !hx || !hy || !rev || !pixels) return -1;
  g_mutex_lock(&p->pixels_lock);
  Cursor *c=&p->cursor;
  if (!p->have_frame || p->sequence!=seq || !c->known) goto done;
  if (!c->visible || c->x<(int32_t)p->crop_x || c->y<(int32_t)p->crop_y ||
      (int64_t)c->x>=p->crop_x+p->width || (int64_t)c->y>=p->crop_y+p->height) {
    result=0; goto done;
  }
  uint32_t dw=MAX(1,MIN(CURSOR_SIDE,(uint64_t)c->w*outw/p->width));
  uint32_t dh=MAX(1,MIN(CURSOR_SIDE,(uint64_t)c->h*outh/p->height));
  if ((uint64_t)dw*dh*4>cap) goto done;
  *nx=(uint16_t)((uint64_t)(c->x-p->crop_x)*65535/MAX(1,p->width-1));
  *ny=(uint16_t)((uint64_t)(c->y-p->crop_y)*65535/MAX(1,p->height-1));
  *w=dw; *h=dh; *hx=MIN(dw-1,(uint64_t)c->hx*dw/c->w);
  *hy=MIN(dh-1,(uint64_t)c->hy*dh/c->h); *rev=c->revision;
  for (uint32_t y=0;y<dh;++y) for (uint32_t x=0;x<dw;++x)
    memcpy(pixels+((size_t)y*dw+x)*4,c->pixels+((size_t)(y*c->h/dh)*c->w+x*c->w/dw)*4,4);
  result=1;
done:
  g_mutex_unlock(&p->pixels_lock);
  return portal_closed(p)?-1:result;
}
API uint64_t kvm_portal_geometry(void *handle)
{
  Portal *p=handle;
  uint64_t result=0;
  if (!p || portal_closed(p)) return 0;
  unsigned n=p->owner?1:p->count;
  for (unsigned i=0;i<n;++i) {
    Portal *q=stream_at(p,i);
    g_mutex_lock(&q->pixels_lock);
    result+=q->geometry_revision;
    g_mutex_unlock(&q->pixels_lock);
  }
  return portal_closed(p)?0:result;
}
API void kvm_portal_rate(void *handle,int fps)
{
  Portal *p=handle;
  if (!p || fps<1 || fps>60) return;
  for (unsigned i=0;i<(p->owner?1:p->count);++i) {
    Portal *q=stream_at(p,i);
    g_mutex_lock(&q->pixels_lock); q->fps=fps; q->last_process_us=0; g_mutex_unlock(&q->pixels_lock);
  }
}
API int kvm_portal_alive(void *handle)
{
  Portal *p=handle;
  return p && !portal_closed(p);
}
API void kvm_portal_active(void *handle,int active)
{
  Portal *p=handle;
  if (!p || p->owner || !p->loop || !p->pw_started || portal_closed(p)) return;
  pw_thread_loop_lock(p->loop);
  for (unsigned i=0;i<p->count;++i) {
    Portal *q=stream_at(p,i);
    g_atomic_int_set(&q->enabled,active!=0);
    if (!active) {
      release_held(q);
      g_mutex_lock(&q->pixels_lock);
      q->have_frame=FALSE; q->delivered_geometry=0; q->last_process_us=0;
      memset(&q->pending_cursor,0,sizeof(q->pending_cursor)); memset(&q->cursor,0,sizeof(q->cursor));
      g_mutex_unlock(&q->pixels_lock);
    }
    if (pw_stream_set_active(q->stream,active!=0)<0) revoke_portal(p);
  }
  pw_thread_loop_unlock(p->loop);
}
static int notify(Portal *p, const char *method, GVariant *args)
{
  GVariant *r;
  if (!p || !p->control || !kvm_portal_alive(p))
  {
    if (args)
    {
      g_variant_ref_sink(args);
      g_variant_unref(args);
    }
    return 0;
  }
  /* Bounded synchronous call: no infinite asynchronous input queue. */
  r = g_dbus_connection_call_sync(p->bus, BUS, PATH, RD, method, args, NULL, G_DBUS_CALL_FLAGS_NONE,
                                  1000, NULL, NULL);
  if (!r)
    return 0;
  g_variant_unref(r);
  return 1;
}
API int kvm_portal_pointer(void *handle, int action, int button, uint16_t nx, uint16_t ny)
{
  Portal *p = handle;
  int ok;
  uint64_t geometry;
  double x, y;
  if (!p || !p->control || action < 0 || action > 2 || button < 0 || button > 3)
    return 0;
  g_mutex_lock(&p->pixels_lock);
  if (!p->have_frame || !p->source_w || !p->source_h || p->delivered_geometry != p->geometry_revision)
  {
    g_mutex_unlock(&p->pixels_lock);
    // Button releases remain allowed while the image is paused.
    if (action == 2 && button > 0)
    {
      int code = button == 1 ? 272 : button == 2 ? 273 : 274;
      return notify(p, "NotifyPointerButton",
                    g_variant_new("(o@a{sv}iu)", p->session, empty_options(), code, (guint)0));
    }
    return 0;
  }
  geometry = p->geometry_revision;
  x = (p->crop_x + (double)nx * (p->width - 1) / 65535.0) * p->logical_w / p->source_w;
  y = (p->crop_y + (double)ny * (p->height - 1) / 65535.0) * p->logical_h / p->source_h;
  if (x > p->logical_w - 1)
    x = p->logical_w - 1;
  if (y > p->logical_h - 1)
    y = p->logical_h - 1;
  g_mutex_unlock(&p->pixels_lock);
  ok = notify(p, "NotifyPointerMotionAbsolute",
              g_variant_new("(o@a{sv}udd)", p->session, empty_options(), p->node, x, y));
  if (action)
  {
    int code = button == 1 ? 272 : button == 2 ? 273 : button == 3 ? 274 : -1;
    if (code < 0)
      return 0;
    if (action == 1)
    {
      g_mutex_lock(&p->pixels_lock);
      gboolean current = p->have_frame && p->geometry_revision == geometry &&
                         p->delivered_geometry == geometry;
      g_mutex_unlock(&p->pixels_lock);
      if (!ok || !current) return 0;
    }
    return notify(p, "NotifyPointerButton",
                  g_variant_new("(o@a{sv}iu)", p->session, empty_options(), code,
                                (guint)(action == 1))) &&
           ok;
  }
  return ok;
}
API int kvm_portal_key(void *handle, uint32_t keysym, int down)
{
  Portal *p = handle;
  if (!p || !keysym || keysym > INT32_MAX)
    return 0;
  if (down)
  {
    gboolean have_frame;
    g_mutex_lock(&p->pixels_lock);
    have_frame = p->have_frame && p->delivered_geometry == p->geometry_revision;
    g_mutex_unlock(&p->pixels_lock);
    if (!have_frame)
      return 0;
  }
  return notify(
    p, "NotifyKeyboardKeysym",
    g_variant_new("(o@a{sv}iu)", p->session, empty_options(), (gint)keysym, (guint)(down != 0)));
}
API int kvm_portal_wheel_axis(void *handle, int steps, int axis)
{
  Portal *p = handle;
  gboolean have_frame;
  if (!p || steps < -20 || steps > 20 || !steps || axis < 0 || axis > 1)
    return 0;
  g_mutex_lock(&p->pixels_lock);
  have_frame = p->have_frame && p->delivered_geometry == p->geometry_revision;
  g_mutex_unlock(&p->pixels_lock);
  if (!have_frame)
    return 0;
  return notify(p, "NotifyPointerAxisDiscrete",
                g_variant_new("(o@a{sv}ui)", p->session, empty_options(), (guint)axis, (gint)-steps));
}

API int kvm_portal_wheel(void *handle, int steps)
{
  return kvm_portal_wheel_axis(handle, steps, 0);
}

API int kvm_portal_abi(void)
{
  return 3;
}

/* Drives the real PipeWire callbacks with simulated buffers and a real timer.
 * No desktop, portal, daemon or consent is involved. */
#define _POSIX_C_SOURCE 200809L
#include <gio/gio.h>
#include <gio/gunixfdlist.h>
#include <pipewire/pipewire.h>
#include <spa/param/video/format-utils.h>
#include <spa/buffer/meta.h>
#include <spa/param/buffers.h>
#include <stdbool.h>
#define COUNT 4
#define SIDE 64
static struct pw_buffer pool[COUNT], *fifo[COUNT];
static bool available[COUNT];
static int queued;
static void check(bool ok, const char *name)
{
  if (!ok) { fprintf(stderr, "FAIL: %s\n", name); exit(1); }
}
static struct pw_buffer *mock_dequeue(struct pw_stream *s)
{
  (void)s;
  if (!queued) return NULL;
  struct pw_buffer *b = fifo[0];
  --queued;
  for (int i = 0; i < queued; ++i) fifo[i] = fifo[i + 1];
  return b;
}
static int mock_queue(struct pw_stream *s, struct pw_buffer *b)
{
  (void)s;
  check(!available[b - pool], "buffer returned twice");
  available[b - pool] = true;
  return 0;
}
static int mock_active(struct pw_stream *s, bool active) { (void)s; (void)active; return 0; }
#define pw_stream_dequeue_buffer mock_dequeue
#define pw_stream_queue_buffer mock_queue
#define pw_stream_set_active mock_active
#include "../native/linux/kvm_portal.c"

static uint8_t planes[COUNT][SIDE * SIDE * 4];
static struct spa_chunk chunks[COUNT];
static struct spa_data datas[COUNT];
static struct spa_buffer buffers[COUNT];
static Portal portal;

/* value<0 is a cursor-only buffer without pixels */
static void deliver(int value)
{
  int i = 0;
  pw_thread_loop_lock(portal.loop);
  while (i < COUNT && !available[i]) ++i;
  check(i < COUNT, "producer starved");
  available[i] = false;
  memset(planes[i], value < 0 ? 0 : value, sizeof(planes[i]));
  chunks[i] = (struct spa_chunk){.size = value < 0 ? 0 : sizeof(planes[i]), .stride = SIDE * 4};
  fifo[queued++] = &pool[i];
  stream_process(&portal);
  pw_thread_loop_unlock(portal.loop);
}
static int current(void)
{
  static uint8_t out[SIDE * SIDE * 3];
  int w, h;
  char error[128] = "";
  return kvm_portal_read(&portal, out, sizeof(out), SIDE, SIDE, &w, &h, error, 128) == 1 ? out[0] : -1;
}
static bool all_returned(void)
{
  bool ok = true;
  pw_thread_loop_lock(portal.loop);
  for (int i = 0; i < COUNT; ++i) ok = ok && available[i];
  pw_thread_loop_unlock(portal.loop);
  return ok;
}
int main(void)
{
  pw_init(NULL, NULL);
  for (int i = 0; i < COUNT; ++i)
  {
    datas[i] = (struct spa_data){.type = SPA_DATA_MemPtr, .maxsize = sizeof(planes[i]),
                                 .data = planes[i], .chunk = &chunks[i]};
    buffers[i] = (struct spa_buffer){.n_datas = 1, .datas = &datas[i]};
    pool[i].buffer = &buffers[i];
    available[i] = true;
  }
  g_mutex_init(&portal.pixels_lock);
  portal.count = 1;
  portal.enabled = 1;
  portal.fps = 5;
  portal.cursor_mode = 4;
  portal.pw_started = TRUE;
  portal.format.format = SPA_VIDEO_FORMAT_BGRx;
  portal.format.size = SPA_RECTANGLE(SIDE, SIDE);
  portal.logical_w = portal.logical_h = SIDE;
  portal.loop = pw_thread_loop_new("test", NULL);
  check(portal.loop != NULL, "loop");
  portal.hold_timer = pw_loop_add_timer(pw_thread_loop_get_loop(portal.loop), hold_expired, &portal);
  check(portal.hold_timer && pw_thread_loop_start(portal.loop) == 0, "timer");

  deliver(10); deliver(200);
  check(current() == 10, "cadence ceiling ignored");
  g_usleep(400000);
  check(current() == 200, "last image lost when the desktop became idle");
  check(all_returned(), "buffer leaked");

  deliver(20); deliver(30); deliver(40); deliver(-1);
  g_usleep(400000);
  check(current() == 40, "cursor-only update replaced a pending image");

  deliver(50); deliver(60);
  pw_thread_loop_lock(portal.loop);
  stream_format(&portal, SPA_PARAM_Format, NULL);
  pw_thread_loop_unlock(portal.loop);
  check(all_returned(), "renegotiation kept a buffer");

  g_usleep(400000);
  deliver(70); deliver(80);
  kvm_portal_active(&portal, 0);
  check(all_returned(), "pause kept a buffer");
  g_usleep(300000);
  check(current() == -1, "pixels published while paused");

  kvm_portal_active(&portal, 1);
  deliver(90); deliver(91);
  pw_thread_loop_lock(portal.loop);
  struct pw_buffer *held = portal.held;
  check(held != NULL, "no pending image");
  stream_remove_buffer(&portal, held);
  check(portal.held == NULL, "removed buffer still referenced");
  pw_thread_loop_unlock(portal.loop);
  pw_thread_loop_stop(portal.loop);
  puts("PASS: portal cadence keeps the last image and returns every buffer");
  return 0;
}

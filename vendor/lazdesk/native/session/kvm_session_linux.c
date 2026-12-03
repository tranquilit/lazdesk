/* Linux graphical-session guard. Resolve the session owning the captured
 * desktop, not just the cgroup of the process running the capture. No shell
 * commands or libsystemd development headers are needed.
 *
 * A single capture thread owns this handle. LockedHint is advisory: the
 * desktop must report lock/unlock events to logind. Unknown is fail-closed
 * in strict mode. Never choose a different session merely because it is active.
 */
#define _POSIX_C_SOURCE 200809L
#include <dlfcn.h>
#include <errno.h>
#include <limits.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <unistd.h>

#define API __attribute__((visibility("default")))
#define LOGIN_SERVICE "org.freedesktop.login1"
#define LOGIN_MANAGER LOGIN_SERVICE ".Manager"
#define LOGIN_SESSION LOGIN_SERVICE ".Session"
#define LOGIN_PATH "/org/freedesktop/login1"

typedef struct sd_bus sd_bus;
typedef struct sd_bus_message sd_bus_message;
typedef struct sd_bus_error sd_bus_error;

typedef enum
{
  SESSION_UNKNOWN = 0,
  SESSION_ACTIVE = 1,
  SESSION_LOCKED = 2,
  SESSION_INACTIVE = 3,
  SESSION_DIFFERENT = 4
} SessionStatus;

typedef enum
{
  MATCH_UNKNOWN = -1,
  MATCH_NO = 0,
  MATCH_YES = 1
} SessionMatch;

typedef struct
{
  void *lib;
  sd_bus *bus;
  char *session;
  char *path;
  uint64_t timestamp;
  uid_t uid;
  int x11;
  unsigned display;
  char diagnostic[384];

  int (*pid_session)(pid_t, char **);
  int (*uid_sessions)(uid_t, int, char ***);
  int (*session_uid)(const char *, uid_t *);
  int (*session_class)(const char *, char **);
  int (*session_type)(const char *, char **);
  int (*session_display)(const char *, char **);
  int (*session_state)(const char *, char **);
  int (*open_system)(sd_bus **);
  sd_bus *(*bus_unref)(sd_bus *);
  int (*timeout)(sd_bus *, uint64_t);
  int (*call)(sd_bus *, const char *, const char *, const char *, const char *, sd_bus_error *,
              sd_bus_message **, const char *, ...);
  int (*read)(sd_bus_message *, const char *, ...);
  sd_bus_message *(*message_unref)(sd_bus_message *);
  int (*property)(sd_bus *, const char *, const char *, const char *, const char *, sd_bus_error *,
                  char, void *);
} KvmSession;

static void diagnostic(KvmSession *s, const char *format, ...)
{
  va_list args;
  va_start(args, format);
  vsnprintf(s->diagnostic, sizeof(s->diagnostic), format, args);
  va_end(args);
}

static void copy_diagnostic(char *dest, size_t capacity, const char *text)
{
  if (dest && capacity)
    snprintf(dest, capacity, "%s", text);
}

/* X11 display names may include a screen suffix, e.g. :10.0 vs :10.
 * Only local Unix-domain display names are eligible. In particular,
 * localhost:10.0 (often an SSH forwarded display) is not :10.0.
 */
static int local_display(const char *name, unsigned *number)
{
  unsigned value = 0;
  const char *p = name;
  if (!p)
    return 0;
  if (!strncmp(p, "unix/", 5))
    p += 5;
  else if (!strncmp(p, "unix:", 5))
    p += 4;
  if (*p++ != ':' || *p < '0' || *p > '9')
    return 0;
  do
  {
    unsigned digit = (unsigned)(*p++ - '0');
    if (value > (UINT_MAX - digit) / 10)
      return 0;
    value = value * 10 + digit;
  } while (*p >= '0' && *p <= '9');
  if (*p == '.')
  {
    p++;
    if (*p < '0' || *p > '9')
      return 0;
    do
      p++;
    while (*p >= '0' && *p <= '9');
  }
  if (*p)
    return 0;
  *number = value;
  return 1;
}

static int user_class(const char *klass)
{
  return !strcmp(klass, "user") || !strcmp(klass, "user-early") ||
    !strcmp(klass, "user-light") || !strcmp(klass, "user-early-light");
}

/* Check metadata only. Do not filter on Active or LockedHint while choosing
 * the session: a locked/inactive matching session must not be replaced with
 * another, active desktop belonging to the same user.
 */
static SessionMatch match_session(KvmSession *s, const char *id)
{
  uid_t uid;
  unsigned display;
  char *klass = NULL, *type = NULL, *name = NULL;
  SessionMatch result = MATCH_UNKNOWN;

  if (!id || !*id || s->session_uid(id, &uid) < 0)
    goto done;
  if (uid != s->uid)
  {
    result = MATCH_NO;
    goto done;
  }
  if (s->session_class(id, &klass) < 0 || !klass)
    goto done;
  if (!user_class(klass))
  {
    result = MATCH_NO;
    goto done;
  }
  if (s->session_type(id, &type) < 0 || !type)
    goto done;
  if (strcmp(type, s->x11 ? "x11" : "wayland"))
  {
    result = MATCH_NO;
    goto done;
  }
  if (!s->x11)
  {
    result = MATCH_YES; // only used for a PID-bound Wayland session
    goto done;
  }
  if (s->session_display(id, &name) < 0 || !name || !*name)
    goto done;
  result = local_display(name, &display) && display == s->display ? MATCH_YES : MATCH_NO;
done:
  free(name);
  free(type);
  free(klass);
  return result;
}

static void free_sessions(char **sessions)
{
  if (!sessions)
    return;
  for (char **p = sessions; *p; p++)
    free(*p);
  free(sessions);
}

/* Resolve via PID first. A known conflicting PID identity is not a reason
 * to try a less authoritative source. A missing PID identity is normal for
 * GUI terminals started by systemd --user / D-Bus activation.
 *
 * In that case validate XDG_SESSION_ID as a hint, then enumerate all sessions
 * of the current UID (including inactive and closing ones). Require exactly
 * one matching X11 display even when the hint is valid. Wayland has no
 * comparable logind Display property: do not guess based on UID or a hint.
 */
static SessionStatus resolve_session(KvmSession *s, char **id, const char **source)
{
  char **sessions = NULL;
  const char *hint, *match = NULL;
  int count = 0, incomplete = 0, hint_matches, r;
  SessionStatus result = SESSION_UNKNOWN;

  r = s->pid_session(0, id);
  if (r >= 0 && *id && **id)
  {
    SessionMatch status = match_session(s, *id);
    if (status == MATCH_YES)
    {
      *source = "PID";
      return SESSION_ACTIVE;
    }
    diagnostic(s, "PID session %s does not match the captured desktop or its metadata is unavailable", *id);
    return status == MATCH_NO ? SESSION_DIFFERENT : SESSION_UNKNOWN;
  }
  free(*id);
  *id = NULL;
  if (r != -ENODATA)
  {
    diagnostic(s, "Cannot resolve process logind session (status %d)", r);
    return SESSION_UNKNOWN;
  }
  if (!s->x11)
  {
    diagnostic(s, "No PID-bound Wayland session; logind cannot identify the portal desktop by DISPLAY");
    return SESSION_UNKNOWN;
  }

  hint = getenv("XDG_SESSION_ID");
  hint_matches = hint && *hint && match_session(s, hint) == MATCH_YES;
  r = s->uid_sessions(s->uid, -1, &sessions);
  if (r < 0)
  {
    diagnostic(s, "Cannot enumerate logind sessions for UID %u (status %d)", (unsigned)s->uid, r);
    goto done;
  }
  for (char **p = sessions; p && *p; p++)
  {
    SessionMatch status = match_session(s, *p);
    if (status == MATCH_YES)
    {
      match = *p;
      count++;
    }
    else if (status == MATCH_UNKNOWN)
      incomplete = 1;
  }
  if (count > 1)
    diagnostic(s, "Ambiguous logind sessions for UID %u and X11 DISPLAY=:%u", (unsigned)s->uid, s->display);
  else if (incomplete)
    diagnostic(s, "Incomplete logind session metadata for UID %u; cannot verify a unique DISPLAY=:%u", (unsigned)s->uid, s->display);
  else if (count == 0)
    diagnostic(s, "No logind X11 user session matches UID %u and DISPLAY=:%u", (unsigned)s->uid, s->display);
  else if (hint_matches && strcmp(hint, match))
    diagnostic(s, "Logind session list changed during XDG_SESSION_ID verification");
  else
  {
    *id = strdup(match);
    if (*id)
    {
      *source = hint_matches ? "XDG_SESSION_ID + DISPLAY" : "UID + DISPLAY";
      result = SESSION_ACTIVE;
    }
    else
      diagnostic(s, "Cannot allocate session identity");
  }
done:
  free_sessions(sessions);
  return result;
}

API uint32_t lazdesk_session_abi(void)
{
  return 0x00090001; // existing ABI retained; new entry points are additive
}

API void lazdesk_session_close(void *opaque)
{
  KvmSession *s = opaque;
  if (!s)
    return;
  if (s->bus && s->bus_unref)
    s->bus_unref(s->bus);
  free(s->session);
  free(s->path);
  if (s->lib)
    dlclose(s->lib);
  free(s);
}

API void *lazdesk_session_open_for_backend(const char *backend, const char *display,
                                          char *error, size_t capacity)
{
  KvmSession *s = calloc(1, sizeof(*s));
  if (!s)
  {
    copy_diagnostic(error, capacity, "allocation failed");
    return NULL;
  }
  copy_diagnostic(error, capacity, "");
  s->uid = getuid();
  if (backend && !strcmp(backend, "x11"))
  {
    s->x11 = 1;
    if (!local_display(display, &s->display))
    {
      diagnostic(s, "Cannot verify a non-local or missing X11 DISPLAY");
      goto fail;
    }
  }
  else if (!backend || strcmp(backend, "wayland"))
  {
    diagnostic(s, "Unsupported session guard backend");
    goto fail;
  }
  s->lib = dlopen("libsystemd.so.0", RTLD_NOW | RTLD_LOCAL);
  if (!s->lib)
  {
    const char *e = dlerror();
    diagnostic(s, "libsystemd.so.0: %s", e ? e : "failed to load");
    goto fail;
  }
#define GET(field, name)                         \
  do                                            \
  {                                             \
    *(void **)(&s->field) = dlsym(s->lib, name); \
    if (!s->field)                             \
    {                                           \
      diagnostic(s, "libsystemd.so.0: missing symbol %s", name); \
      goto fail;                                \
    }                                           \
  } while (0)
  GET(pid_session, "sd_pid_get_session");
  GET(uid_sessions, "sd_uid_get_sessions");
  GET(session_uid, "sd_session_get_uid");
  GET(session_class, "sd_session_get_class");
  GET(session_type, "sd_session_get_type");
  GET(session_display, "sd_session_get_display");
  GET(session_state, "sd_session_get_state");
  GET(open_system, "sd_bus_open_system");
  GET(bus_unref, "sd_bus_unref");
  GET(timeout, "sd_bus_set_method_call_timeout");
  GET(call, "sd_bus_call_method");
  GET(read, "sd_bus_message_read");
  GET(message_unref, "sd_bus_message_unref");
  GET(property, "sd_bus_get_property_trivial");
#undef GET
  return s;
fail:
  copy_diagnostic(error, capacity, s->diagnostic);
  lazdesk_session_close(s);
  return NULL;
}

/* Compatibility with existing callers of ABI 0x00090001 using auto mode.
 * New callers should pass the selected backend and actual XDisplayString.
 */
API void *lazdesk_session_open_ex(char *error, size_t capacity)
{
  const char *type = getenv("XDG_SESSION_TYPE");
  return lazdesk_session_open_for_backend(type && !strcmp(type, "wayland") ? "wayland" : "x11",
    getenv("DISPLAY"), error, capacity);
}

API void *lazdesk_session_open(void)
{
  return lazdesk_session_open_ex(NULL, 0);
}

static int session_property(KvmSession *s, const char *name, char type, void *value)
{
  return s->property(s->bus, LOGIN_SERVICE, s->path, LOGIN_SESSION, name, NULL, type, value);
}

/* The identity is local session metadata, never a credential. Pin both the
 * session ID and logind creation timestamp. Never silently rebind after a
 * new login or a changed mapping from the captured display to a session.
 */
API int lazdesk_session_poll_ex(void *opaque, char *identity, size_t capacity,
                              char *detail, size_t detail_capacity)
{
  KvmSession *s = opaque;
  sd_bus_message *reply = NULL;
  char *id = NULL, *state = NULL;
  const char *path = NULL, *source = NULL;
  uint64_t timestamp = 0;
  int active = 0, locked = 0;
  SessionStatus result = SESSION_UNKNOWN;

  copy_diagnostic(detail, detail_capacity, "Invalid session guard handle or identity buffer");
  if (!identity || capacity < 2)
    return SESSION_UNKNOWN;
  identity[0] = 0;
  if (!s)
    return SESSION_UNKNOWN;
  result = resolve_session(s, &id, &source);
  if (result != SESSION_ACTIVE)
    goto done;
  if (s->session && strcmp(s->session, id))
  {
    diagnostic(s, "Captured desktop changed logind session (%s to %s)", s->session, id);
    result = SESSION_DIFFERENT;
    goto done;
  }
  result = SESSION_UNKNOWN;
  if (!s->bus)
  {
    if (s->open_system(&s->bus) < 0 || !s->bus || s->timeout(s->bus, 150000) < 0)
    {
      diagnostic(s, "Cannot connect to system logind D-Bus");
      goto busfail;
    }
  }
  if (!s->path)
  {
    if (s->call(s->bus, LOGIN_SERVICE, LOGIN_PATH, LOGIN_MANAGER, "GetSession", NULL, &reply,
                "s", id) < 0 || s->read(reply, "o", &path) < 0 || !path ||
        !(s->path = strdup(path)))
    {
      diagnostic(s, "Cannot resolve logind object for session %s", id);
      goto busfail;
    }
    reply = s->message_unref(reply);
  }
  if (session_property(s, "TimestampMonotonic", 't', &timestamp) < 0 || !timestamp ||
      session_property(s, "Active", 'b', &active) < 0 ||
      session_property(s, "LockedHint", 'b', &locked) < 0)
  {
    diagnostic(s, "Cannot query logind TimestampMonotonic/Active/LockedHint for session %s", id);
    goto busfail;
  }
  if (s->session && s->timestamp != timestamp)
  {
    diagnostic(s, "Logind session %s was replaced", id);
    result = SESSION_DIFFERENT;
    goto done;
  }
  if (locked)
  {
    diagnostic(s, "Logind session %s is locked", id);
    result = SESSION_LOCKED;
    goto done;
  }
  if (!active)
  {
    diagnostic(s, "Logind session %s is inactive", id);
    result = SESSION_INACTIVE;
    goto done;
  }
  if (s->session_state(id, &state) < 0 || !state)
  {
    diagnostic(s, "Cannot query logind State for session %s", id);
    goto done;
  }
  if (strcmp(state, "active"))
  {
    diagnostic(s, "Logind session %s is not active (State=%s)", id, state);
    result = SESSION_INACTIVE;
    goto done;
  }
  if (!s->session)
  {
    s->session = strdup(id);
    if (!s->session)
    {
      diagnostic(s, "Cannot pin logind session identity");
      goto done;
    }
    s->timestamp = timestamp;
  }
  int len = snprintf(identity, capacity, "%u:%s", (unsigned)s->uid, id);
  if (len < 0 || (size_t)len >= capacity)
  {
    identity[0] = 0;
    diagnostic(s, "Logind session identity buffer too small");
    goto done;
  }
  if (s->x11)
    diagnostic(s, "Verified logind session %s (UID %u, DISPLAY=:%u, via %s)", id,
      (unsigned)s->uid, s->display, source);
  else
    diagnostic(s, "Verified logind session %s (UID %u, Wayland, via %s)", id,
      (unsigned)s->uid, source);
  result = SESSION_ACTIVE;
  goto done;
busfail:
  if (reply)
    reply = s->message_unref(reply);
  if (s->bus)
    s->bus = s->bus_unref(s->bus);
  free(s->path);
  s->path = NULL;
done:
  if (reply)
    s->message_unref(reply);
  if (!s->session)
  {
    free(s->path);
    s->path = NULL;
  }
  free(state);
  free(id);
  copy_diagnostic(detail, detail_capacity, s->diagnostic);
  return result;
}

API int lazdesk_session_poll(void *opaque, char *identity, size_t capacity)
{
  return lazdesk_session_poll_ex(opaque, identity, capacity, NULL, 0);
}

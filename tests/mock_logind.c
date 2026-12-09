/* Test-only libsystemd.so.0 replacement for the Pascal X11 guard.
 * The library exports the actual fixed-argument ABI used by the guard and
 * supplies heap-allocated strings, session lists and bus/message handles.
 * Never install or distribute this library alongside the application.
 */
#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <unistd.h>

#define LOGIN_SERVICE "org.freedesktop.login1"
#define LOGIN_MANAGER LOGIN_SERVICE ".Manager"
#define LOGIN_SESSION LOGIN_SERVICE ".Session"
#define LOGIN_PATH "/org/freedesktop/login1"
#define TIMEOUT_US 150000

typedef struct {
  const char *id, *klass, *type, *display, *state;
  uid_t uid;
  int active, locked;
  uint64_t timestamp;
} Session;

typedef struct { uint64_t timeout; } sd_bus;
typedef struct { char *value; int reply; } sd_bus_message;
typedef struct {
  const char *name, *message;
  int need_free;
} sd_bus_error;

static Session sessions[3];
static int scenario, list_calls, live_buses, live_messages, live_errors;
static const char *pid_id;

/* The Pascal test changes only synthetic metadata, not the host desktop. */
void ld_mock_case(int value)
{
  scenario = value;
  list_calls = 0;
  pid_id = NULL;
  sessions[0] = (Session){"local", "user", "x11", ":0", "active", getuid(), 1, 0, 100};
  sessions[1] = (Session){"rdp", "user", "x11", ":10", "active", getuid(), 1, 0, 200};
  sessions[2] = (Session){"tty", "user", "tty", NULL, "active", getuid(), 1, 0, 300};
  switch (scenario) {
    case 1: pid_id = "rdp"; break;
    case 2: pid_id = "local"; break;
    case 3: sessions[1].locked = 1; break;
    case 4: sessions[1].active = 0; break;
    case 5: sessions[1].id = "replacement"; break;
    case 6: sessions[1].timestamp++; break;
    case 7: sessions[0].display = ":10.1"; sessions[0].locked = 1; sessions[0].active = 0; break;
    case 8: sessions[1].uid = getuid() + 1; break;
    case 9: sessions[1].klass = "greeter"; break;
    case 10: sessions[1].display = NULL; break;
    case 11: sessions[1].display = ":11"; break;
    case 12: sessions[1].state = "closing"; break;
    case 13: sessions[1].type = "wayland"; break;
    case 21: sessions[1].timestamp = 0; break;
    case 22: sessions[1].display = "localhost:10"; break;
    case 23: sessions[1].klass = "user-early-light"; break;
    case 24: sessions[1].display = "unix/:10.2"; break;
    case 25: sessions[0].display = NULL; sessions[2].uid = getuid() + 1; break;
    case 26: sessions[0].display = ""; sessions[2].uid = getuid() + 1; break;
    case 30: sessions[0].display = ":10"; sessions[0].klass = NULL; break;
    case 31: sessions[0].display = ":10"; sessions[0].type = NULL; break;
    case 32: sessions[0].display = NULL; pid_id = "local"; break;
    case 33: sessions[0].display = NULL; sessions[1].locked = 1; break;
    case 34: sessions[0].display = ""; sessions[1].active = 0; break;
    case 41: sessions[0].display = NULL; sessions[0].klass = NULL;
             sessions[0].type = NULL; break;
    case 42: sessions[0].display = ":10"; sessions[1].display = NULL; break;
    case 45: sessions[1].display = NULL; break;
    case 48: sessions[1].locked = 1; break;
    case 52: sessions[1].display = NULL; break;
    case 53: sessions[2].display = ":10"; sessions[2].type = "x11"; break;
    case 54: sessions[0].display = ":10"; break;
    case 58: pid_id = "rdp"; break;
    default: break;
  }
}

int ld_mock_list_calls(void) { return list_calls; }
int ld_mock_live_handles(void) { return live_buses + live_messages + live_errors; }
int ld_mock_live_messages(void) { return live_messages + live_errors; }
size_t ld_mock_error_size(void) { return sizeof(sd_bus_error); }

/* The on-disk UID list intentionally retains IDs missing from session files. */
static int missing_file(const char *id)
{
  if (!strcmp(id, "local"))
    return (scenario >= 47 && scenario <= 53) || scenario == 55 ||
           scenario == 56 || scenario == 57;
  if (!strcmp(id, "tty"))
    return scenario == 51;
  if (!strcmp(id, "rdp"))
    return scenario == 54 || scenario == 58;
  return 0;
}

static Session *find_session(const char *id)
{
  for (size_t i = 0; i < sizeof(sessions) / sizeof(sessions[0]); ++i)
    if (!strcmp(id, sessions[i].id))
      return &sessions[i];
  return NULL;
}

static int copy_string(const char *value, char **out)
{
  *out = value ? strdup(value) : NULL;
  return *out ? 0 : -ENODATA;
}

int sd_pid_get_session(pid_t pid, char **out)
{
  assert(pid == 0);
  *out = NULL;
  if (scenario == 14)
    return -EIO;
  return copy_string(pid_id, out);
}

int sd_uid_get_sessions(uid_t uid, int require_active, char ***out)
{
  assert(require_active < 0);
  ++list_calls;
  *out = NULL;
  if (scenario == 15)
    return -EIO;
  if (scenario == 40)
    return 0;
  char **list = calloc(4, sizeof(*list));
  assert(list);
  int n = 0;
  for (size_t i = 0; i < sizeof(sessions) / sizeof(sessions[0]); ++i)
    if (sessions[i].uid == uid &&
        !((scenario == 28 || scenario == 43) && list_calls > 1 && i == 0)) {
      list[n] = strdup(sessions[i].id);
      assert(list[n]);
      ++n;
    }
  *out = list;
  return n;
}

int sd_session_get_uid(const char *id, uid_t *out)
{
  Session *s = find_session(id);
  if (!s || missing_file(id) || ((scenario == 28 || scenario == 29) && list_calls > 0 &&
      !strcmp(id, "local")))
    return -ENXIO;
  if (scenario == 46 && !strcmp(id, "local"))
    return -EACCES;
  *out = s->uid;
  return 0;
}

#define GET_STRING(name, field) \
  int sd_session_get_##name(const char *id, char **out) { \
    Session *s = find_session(id); \
    if (!s) { *out = NULL; return -ENXIO; } \
    return copy_string(s->field, out); \
  }
GET_STRING(class, klass)
GET_STRING(type, type)
#undef GET_STRING

int sd_session_get_display(const char *id, char **out)
{
  Session *s = find_session(id);
  *out = NULL;
  if (!s || (scenario == 43 && list_calls > 0 && !strcmp(id, "local")))
    return -ENXIO;
  if (scenario == 27 && !strcmp(id, "local"))
    return -EIO;
  if (scenario == 44 && !strcmp(id, "local"))
    return 0; /* malformed success, must not be treated as no Display */
  return copy_string(s->display, out);
}

int sd_session_get_state(const char *id, char **out)
{
  Session *s = find_session(id);
  *out = NULL;
  if (!s)
    return -ENXIO;
  if (scenario == 37)
    return -EACCES;
  return copy_string(s->state, out);
}

int sd_bus_open_system(sd_bus **out)
{
  *out = NULL;
  if (scenario == 16)
    return -EIO;
  *out = calloc(1, sizeof(**out));
  assert(*out);
  ++live_buses;
  return 0;
}

sd_bus *sd_bus_unref(sd_bus *bus)
{
  assert(bus && live_buses > 0);
  --live_buses;
  free(bus);
  return NULL;
}

int sd_bus_set_method_call_timeout(sd_bus *bus, uint64_t timeout)
{
  assert(bus && timeout == TIMEOUT_US);
  bus->timeout = timeout;
  return scenario == 17 ? -EIO : 0;
}

static sd_bus_message *new_message(void)
{
  sd_bus_message *m = calloc(1, sizeof(*m));
  assert(m);
  ++live_messages;
  return m;
}

int sd_bus_message_new_method_call(sd_bus *bus, sd_bus_message **out,
    const char *destination, const char *path, const char *iface, const char *member)
{
  assert(bus && !strcmp(destination, LOGIN_SERVICE) && !strcmp(path, LOGIN_PATH) &&
      !strcmp(iface, LOGIN_MANAGER) && !strcmp(member, "GetSession"));
  *out = new_message();
  return 0;
}

int sd_bus_message_append_basic(sd_bus_message *message, char type, const void *value)
{
  assert(message && !message->reply && type == 's' && value);
  assert(!message->value);
  message->value = strdup(value);
  assert(message->value);
  return 0;
}

static int set_error(sd_bus_error *error, const char *name, int status)
{
  assert(error && !error->name && !error->message && !error->need_free);
  error->name = strdup(name);
  error->message = strdup("mock logind error");
  assert(error->name && error->message);
  error->need_free = 1;
  ++live_errors;
  return status;
}

void sd_bus_error_free(sd_bus_error *error)
{
  assert(error);
  if (error->need_free) {
    assert(error->name && error->message && live_errors > 0);
    free((void *)error->name);
    free((void *)error->message);
    --live_errors;
  }
  memset(error, 0, sizeof(*error));
}

int sd_bus_call(sd_bus *bus, sd_bus_message *message, uint64_t timeout,
    sd_bus_error *error, sd_bus_message **out)
{
  assert(bus && timeout == TIMEOUT_US && error && message && message->value);
  assert(!error->name && !error->message && !error->need_free);
  *out = NULL;
  if (missing_file(message->value)) {
    switch (scenario) {
      case 47: case 48: case 51: case 52: case 53: case 54: case 58:
        /* Match the error name, not a particular errno mapping. */
        return set_error(error, LOGIN_SERVICE ".NoSuchSession", -ENOENT);
      case 49:
        return set_error(error, "org.freedesktop.DBus.Error.NoReply", -ETIMEDOUT);
      case 50:
        return -ENXIO; /* an errno alone does not establish absence */
      case 55:
        return set_error(error, "org.freedesktop.DBus.Error.AccessDenied", -EACCES);
      case 56:
        return set_error(error, LOGIN_SERVICE ".NoSuchSession", 0); /* malformed */
      case 57:
        return -EIO; /* unknown system failure */
    }
  }
  if (scenario == 39)
    return -ETIMEDOUT;
  if (scenario == 18 || !find_session(message->value))
    return -EIO;
  sd_bus_message *reply = new_message();
  reply->value = strdup(message->value);
  assert(reply->value);
  reply->reply = 1;
  *out = reply;
  return 1;
}

int sd_bus_message_read_basic(sd_bus_message *message, char type, void *out)
{
  assert(message && message->reply && type == 'o' && out);
  if (scenario == 38)
    return -EIO;
  if (scenario == 19)
    return 0; /* end of message is not a successful object-path read */
  /* A session ID is sufficient as the mock path. It is borrowed until unref. */
  *(const char **)out = message->value;
  return 1;
}

sd_bus_message *sd_bus_message_unref(sd_bus_message *message)
{
  assert(message && live_messages > 0);
  --live_messages;
  free(message->value);
  free(message);
  return NULL;
}

#ifndef LD_MOCK_NO_PROPERTY
int sd_bus_get_property_trivial(sd_bus *bus, const char *destination, const char *path,
    const char *iface, const char *name, sd_bus_error *error, char type, void *out)
{
  assert(bus && bus->timeout == TIMEOUT_US && !strcmp(destination, LOGIN_SERVICE) &&
      !strcmp(iface, LOGIN_SESSION) && !error && out);
  assert(!live_messages); /* the guard must have copied the reply's borrowed path */
  Session *s = find_session(path);
  if (scenario == 20 || !s)
    return -EIO;
  if (!strcmp(name, "TimestampMonotonic")) {
    assert(type == 't');
    *(uint64_t *)out = s->timestamp;
  } else if (!strcmp(name, "Active")) {
    assert(type == 'b');
    if (scenario == 35)
      return -EACCES;
    *(int *)out = s->active;
  } else {
    assert(!strcmp(name, "LockedHint") && type == 'b');
    if (scenario == 36)
      return -ETIMEDOUT;
    *(int *)out = s->locked;
  }
  return 0;
}

#endif

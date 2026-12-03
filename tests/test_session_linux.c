/* Exercise the production resolver and poll path with deterministic logind
 * metadata. No desktop, D-Bus daemon or real session is modified by this test.
 */
#include "../vendor/lazdesk/native/session/kvm_session_linux.c"
#include <assert.h>

typedef struct
{
  const char *id, *klass, *type, *display, *state;
  uid_t uid;
  int active, locked;
  uint64_t timestamp;
} MockSession;

struct sd_bus { int unused; };
struct sd_bus_message { const char *path; };

static MockSession mock[5];
static size_t mock_count;
static const char *pid_id;
static int pid_error, list_error, property_error, list_calls;
static sd_bus bus;
static sd_bus_message reply;
static unsigned tests;

static MockSession *find_session(const char *id)
{
  for (size_t i = 0; i < mock_count; i++)
    if (!strcmp(id, mock[i].id))
      return &mock[i];
  return NULL;
}

static int copy_field(const char *value, char **out)
{
  *out = value ? strdup(value) : NULL;
  return *out ? 0 : -ENODATA;
}

static int mock_pid(pid_t pid, char **out)
{
  assert(pid == 0);
  if (pid_error)
    return pid_error;
  return copy_field(pid_id, out);
}

static int mock_list(uid_t uid, int require_active, char ***out)
{
  assert(require_active < 0); // include locked, inactive and closing sessions
  list_calls++;
  if (list_error)
    return list_error;
  char **list = calloc(mock_count + 1, sizeof(*list));
  assert(list);
  int n = 0;
  for (size_t i = 0; i < mock_count; i++)
    if (mock[i].uid == uid)
    {
      list[n] = strdup(mock[i].id);
      assert(list[n]);
      n++;
    }
  *out = list;
  return n;
}

static int mock_uid(const char *id, uid_t *out)
{
  MockSession *m = find_session(id);
  if (!m)
    return -ENXIO;
  *out = m->uid;
  return 0;
}

static int mock_class(const char *id, char **out)
{
  MockSession *m = find_session(id);
  return m ? copy_field(m->klass, out) : -ENXIO;
}

static int mock_type(const char *id, char **out)
{
  MockSession *m = find_session(id);
  return m ? copy_field(m->type, out) : -ENXIO;
}

static int mock_display(const char *id, char **out)
{
  MockSession *m = find_session(id);
  return m ? copy_field(m->display, out) : -ENXIO;
}

static int mock_state(const char *id, char **out)
{
  MockSession *m = find_session(id);
  return m ? copy_field(m->state, out) : -ENXIO;
}

static int mock_open(sd_bus **out)
{
  *out = &bus;
  return 0;
}

static sd_bus *mock_unref(sd_bus *b)
{
  assert(b == &bus);
  return NULL;
}

static int mock_timeout(sd_bus *b, uint64_t us)
{
  assert(b == &bus && us == 150000);
  return 0;
}

static int mock_call(sd_bus *b, const char *service, const char *path,
                     const char *iface, const char *member, sd_bus_error *error,
                     sd_bus_message **out, const char *types, ...)
{
  assert(b == &bus && !error && !strcmp(service, LOGIN_SERVICE) &&
    !strcmp(path, LOGIN_PATH) && !strcmp(iface, LOGIN_MANAGER) &&
    !strcmp(member, "GetSession") && !strcmp(types, "s"));
  va_list args;
  va_start(args, types);
  const char *id = va_arg(args, const char *);
  va_end(args);
  MockSession *m = find_session(id);
  if (!m)
    return -ENXIO;
  // Use the session ID as the mock object path to detect stale path reuse.
  reply.path = m->id;
  *out = &reply;
  return 0;
}

static int mock_read(sd_bus_message *m, const char *types, ...)
{
  assert(m == &reply && !strcmp(types, "o"));
  va_list args;
  va_start(args, types);
  const char **out = va_arg(args, const char **);
  va_end(args);
  *out = m->path;
  return 1;
}

static sd_bus_message *mock_message_unref(sd_bus_message *m)
{
  assert(m == &reply);
  return NULL;
}

static int mock_property(sd_bus *b, const char *service, const char *path,
                         const char *iface, const char *name, sd_bus_error *error,
                         char type, void *out)
{
  assert(b == &bus && !error && !strcmp(service, LOGIN_SERVICE) &&
    !strcmp(iface, LOGIN_SESSION));
  MockSession *m = find_session(path);
  if (!m || property_error)
    return -EIO;
  if (!strcmp(name, "TimestampMonotonic"))
  {
    assert(type == 't');
    *(uint64_t *)out = m->timestamp;
  }
  else if (!strcmp(name, "Active"))
  {
    assert(type == 'b');
    *(int *)out = m->active;
  }
  else
  {
    assert(!strcmp(name, "LockedHint") && type == 'b');
    *(int *)out = m->locked;
  }
  return 0;
}

static void reset(void)
{
  assert(!unsetenv("XDG_SESSION_ID"));
  mock[0] = (MockSession){ "local", "user", "x11", ":0", "active", getuid(), 1, 0, 100 };
  mock[1] = (MockSession){ "rdp", "user", "x11", ":10", "active", getuid(), 1, 0, 200 };
  mock[2] = (MockSession){ "tty", "user", "tty", NULL, "active", getuid(), 1, 0, 300 };
  mock_count = 3;
  pid_id = NULL;
  pid_error = list_error = property_error = list_calls = 0;
}

static KvmSession *guard(int x11)
{
  KvmSession *s = calloc(1, sizeof(*s));
  assert(s);
  s->uid = getuid();
  s->x11 = x11;
  s->display = 10;
  s->pid_session = mock_pid;
  s->uid_sessions = mock_list;
  s->session_uid = mock_uid;
  s->session_class = mock_class;
  s->session_type = mock_type;
  s->session_display = mock_display;
  s->session_state = mock_state;
  s->open_system = mock_open;
  s->bus_unref = mock_unref;
  s->timeout = mock_timeout;
  s->call = mock_call;
  s->read = mock_read;
  s->message_unref = mock_message_unref;
  s->property = mock_property;
  return s;
}

static void expect(KvmSession *s, SessionStatus expected, const char *id,
                   const char *message)
{
  char identity[256], detail[512], wanted[256];
  int status = lazdesk_session_poll_ex(s, identity, sizeof(identity), detail, sizeof(detail));
  if (status != (int)expected || !strstr(detail, message))
  {
    fprintf(stderr, "Expected state %d / %s, got %d / %s\n", expected, message, status, detail);
    abort();
  }
  if (id)
  {
    snprintf(wanted, sizeof(wanted), "%u:%s", (unsigned)getuid(), id);
    assert(!strcmp(identity, wanted));
  }
  else
    assert(!*identity);
  tests++;
  printf("PASS %u: %s\n", tests, detail);
}

int main(void)
{
  KvmSession *s;
  unsigned number;
  assert(local_display(":10.0", &number) && number == 10);
  assert(local_display("unix:10.1", &number) && number == 10);
  assert(local_display("unix/:10", &number) && number == 10);
  assert(!local_display("localhost:10.0", &number));
  assert(!local_display("remote:10", &number));
  assert(!local_display(":10.bad", &number));
  assert(!local_display(":42949672960", &number));
  assert(!local_display("", &number));
  assert(!local_display(NULL, &number));
  puts("PASS: local display parsing and screen suffixes");

  reset();
  pid_id = "rdp";
  s = guard(1);
  expect(s, SESSION_ACTIVE, "rdp", "via PID");
  assert(!list_calls);
  mock[1].locked = 1;
  expect(s, SESSION_LOCKED, NULL, "locked");
  lazdesk_session_close(s);

  reset();
  assert(!setenv("XDG_SESSION_ID", "rdp", 1));
  s = guard(1);
  expect(s, SESSION_ACTIVE, "rdp", "via XDG_SESSION_ID + DISPLAY");
  assert(list_calls == 1);
  mock[1].active = 0;
  expect(s, SESSION_INACTIVE, NULL, "inactive");
  lazdesk_session_close(s);

  reset();
  s = guard(1);
  expect(s, SESSION_ACTIVE, "rdp", "via UID + DISPLAY");
  mock[1].id = "rdp-new";
  expect(s, SESSION_DIFFERENT, NULL, "changed logind session");
  lazdesk_session_close(s);

  reset();
  assert(!setenv("XDG_SESSION_ID", "local", 1));
  s = guard(1);
  expect(s, SESSION_ACTIVE, "rdp", "via UID + DISPLAY");
  mock[1].timestamp++;
  expect(s, SESSION_DIFFERENT, NULL, "was replaced");
  lazdesk_session_close(s);

  reset();
  assert(!setenv("XDG_SESSION_ID", "stale", 1));
  s = guard(1);
  expect(s, SESSION_ACTIVE, "rdp", "via UID + DISPLAY");
  property_error = 1;
  expect(s, SESSION_UNKNOWN, NULL, "Cannot query logind");
  lazdesk_session_close(s);

  reset();
  assert(!setenv("XDG_SESSION_ID", "rdp", 1));
  mock[0].display = ":10.1";
  mock[0].active = 0;
  mock[0].locked = 1;
  s = guard(1);
  expect(s, SESSION_UNKNOWN, NULL, "Ambiguous");
  lazdesk_session_close(s);

  reset();
  mock[1].uid = getuid() + 1;
  assert(!setenv("XDG_SESSION_ID", "rdp", 1));
  s = guard(1);
  expect(s, SESSION_UNKNOWN, NULL, "No logind X11 user session matches");
  lazdesk_session_close(s);

  reset();
  mock[1].klass = "greeter";
  s = guard(1);
  expect(s, SESSION_UNKNOWN, NULL, "No logind X11 user session matches");
  lazdesk_session_close(s);

  reset();
  mock[1].display = NULL;
  s = guard(1);
  expect(s, SESSION_UNKNOWN, NULL, "Incomplete logind session metadata");
  lazdesk_session_close(s);

  reset();
  mock[1].display = ":11";
  s = guard(1);
  expect(s, SESSION_UNKNOWN, NULL, "No logind X11 user session matches");
  lazdesk_session_close(s);

  reset();
  pid_id = "local";
  assert(!setenv("XDG_SESSION_ID", "rdp", 1));
  s = guard(1);
  expect(s, SESSION_DIFFERENT, NULL, "PID session local does not match");
  assert(!list_calls);
  lazdesk_session_close(s);

  reset();
  pid_error = -EIO;
  s = guard(1);
  expect(s, SESSION_UNKNOWN, NULL, "Cannot resolve process logind session");
  assert(!list_calls);
  lazdesk_session_close(s);

  reset();
  list_error = -EIO;
  s = guard(1);
  expect(s, SESSION_UNKNOWN, NULL, "Cannot enumerate logind sessions");
  lazdesk_session_close(s);

  reset();
  mock[1].state = "closing";
  s = guard(1);
  expect(s, SESSION_INACTIVE, NULL, "State=closing");
  lazdesk_session_close(s);

  reset();
  mock[1].locked = 1;
  s = guard(1);
  expect(s, SESSION_LOCKED, NULL, "locked");
  assert(!s->path && !s->session);
  // An unverified poll must not leave a cached object path for another ID.
  mock[1].id = "replacement";
  mock[1].locked = 0;
  expect(s, SESSION_ACTIVE, "replacement", "via UID + DISPLAY");
  lazdesk_session_close(s);

  reset();
  mock[1].type = "wayland";
  mock[1].display = NULL;
  assert(!setenv("XDG_SESSION_ID", "rdp", 1));
  s = guard(0);
  expect(s, SESSION_UNKNOWN, NULL, "No PID-bound Wayland session");
  assert(!list_calls);
  pid_id = "rdp";
  expect(s, SESSION_ACTIVE, "rdp", "Wayland, via PID");
  lazdesk_session_close(s);

  printf("PASS: %u session poll assertions\n", tests);
  return 0;
}

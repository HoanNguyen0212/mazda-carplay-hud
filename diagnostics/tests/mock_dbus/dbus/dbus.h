#ifndef MOCK_DBUS_H
#define MOCK_DBUS_H

#include <stdint.h>

typedef struct DBusConnection DBusConnection;
typedef struct DBusMessage DBusMessage;
typedef int dbus_bool_t;

typedef struct {
    const char *name;
    const char *message;
} DBusError;

typedef struct {
    int dummy;
} DBusMessageIter;

#define DBUS_TYPE_INVALID 0
#define DBUS_TYPE_UINT32  ((int)'u')
#define DBUS_TYPE_UINT16  ((int)'q')
#define DBUS_TYPE_INT32   ((int)'i')
#define DBUS_TYPE_DOUBLE  ((int)'d')
#define DBUS_TYPE_STRING  ((int)'s')

static inline void dbus_error_init(DBusError *e) { if (e) { e->name = 0; e->message = 0; } }
static inline void dbus_error_free(DBusError *e) { if (e) { e->name = 0; e->message = 0; } }
static inline dbus_bool_t dbus_error_is_set(const DBusError *e) { return e && e->name != 0; }
static inline DBusConnection *dbus_connection_open_private(const char *a, DBusError *e) { (void)a; (void)e; return 0; }
static inline dbus_bool_t dbus_bus_register(DBusConnection *c, DBusError *e) { (void)c; (void)e; return 0; }
static inline dbus_bool_t dbus_connection_get_is_connected(DBusConnection *c) { (void)c; return 0; }
static inline void dbus_connection_close(DBusConnection *c) { (void)c; }
static inline void dbus_connection_unref(DBusConnection *c) { (void)c; }
static inline DBusMessage *dbus_message_new_method_call(const char *d, const char *p, const char *i, const char *m) { (void)d;(void)p;(void)i;(void)m; return 0; }
static inline dbus_bool_t dbus_message_append_args(DBusMessage *m, int t, ...) { (void)m;(void)t; return 0; }
static inline DBusMessage *dbus_connection_send_with_reply_and_block(DBusConnection *c, DBusMessage *m, int to, DBusError *e) { (void)c;(void)m;(void)to;(void)e; return 0; }
static inline void dbus_message_unref(DBusMessage *m) { (void)m; }
static inline dbus_bool_t dbus_message_iter_init(DBusMessage *m, DBusMessageIter *it) { (void)m;(void)it; return 0; }
static inline int dbus_message_iter_get_arg_type(DBusMessageIter *it) { (void)it; return DBUS_TYPE_INVALID; }
static inline void dbus_message_iter_get_basic(DBusMessageIter *it, void *v) { (void)it;(void)v; }

#endif

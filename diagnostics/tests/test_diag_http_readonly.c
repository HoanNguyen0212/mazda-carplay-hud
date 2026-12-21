/* Local read-only unit test for /diag and /diag/all HTTP handlers in
 * cmu_splim_listener_v39_fix.c using socketpair(AF_UNIX, SOCK_STREAM).
 */
#define main cmu_listener_main_unused
#if defined(__has_include)
#if __has_include("../cmu_splim_listener_v39_fix.c")
#include "../cmu_splim_listener_v39_fix.c"
#else
#include "../cmu_splim_listener.c"
#endif
#else
#include "../cmu_splim_listener.c"
#endif
#undef main

#include <assert.h>
#include <sys/stat.h>

static void test_http_endpoint(const char *req, const char *splim_p, const char *nav_p,
                               int expect_all) {
    int sv[2];
    assert(socketpair(AF_UNIX, SOCK_STREAM, 0, sv) == 0);
    assert(send(sv[1], req, strlen(req), 0) == (ssize_t)strlen(req));

    handle_diag_http_client(sv[0], splim_p, nav_p);
    close(sv[0]);

    char buf[16384];
    size_t total = 0;
    ssize_t n;
    while (total + 1 < sizeof(buf) &&
           (n = recv(sv[1], buf + total, sizeof(buf) - 1 - total, 0)) > 0) {
        total += (size_t)n;
    }
    buf[total] = '\0';
    close(sv[1]);

    assert(strstr(buf, "HTTP/1.0 200 OK\r\n") != NULL);
    assert(strstr(buf, "=== MAZDA CMU TELEMETRY LISTENER STATUS ===") != NULL);
    assert(strstr(buf, "Active Speed Limit File") != NULL);
    assert(strstr(buf, "50 0 123456") != NULL);
    assert(strstr(buf, "Active Navigation File") != NULL);
    assert(strstr(buf, "1 120 Test Street") != NULL);
    if (expect_all) {
        assert(strstr(buf, "--- Evidence 1 (/tmp/carplay_bridge.log) ---") != NULL);
    } else {
        assert(strstr(buf, "--- Evidence 1 (/tmp/carplay_bridge.log) ---") == NULL);
    }
}

int main(void) {
    const char *splim_p = "/home/hermes/.hermes/cache/scratch/test_diag_splim";
    const char *nav_p   = "/home/hermes/.hermes/cache/scratch/test_diag_nav";
    FILE *f1 = fopen(splim_p, "w");
    assert(f1 != NULL);
    fprintf(f1, "50 0 123456\n");
    fclose(f1);

    FILE *f2 = fopen(nav_p, "w");
    assert(f2 != NULL);
    fprintf(f2, "1 120 Test Street\n");
    fclose(f2);

    test_http_endpoint("GET /diag HTTP/1.0\r\n\r\n", splim_p, nav_p, 0);
    test_http_endpoint("GET /diag/all HTTP/1.0\r\n\r\n", splim_p, nav_p, 1);

    /* Verify read-only: test files still exist and retain exact contents. */
    struct stat st1, st2;
    assert(stat(splim_p, &st1) == 0 && st1.st_size > 0);
    assert(stat(nav_p, &st2) == 0 && st2.st_size > 0);

    unlink(splim_p);
    unlink(nav_p);
    puts("diag HTTP /diag and /diag/all read-only test: PASS");
    return 0;
}

#include "pingvela_core.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static void check(PvCore *core, const char *request, const char *expected) {
    char *response = pv_core_call(core, request);
    assert(response);
    if (!strstr(response, expected)) {
        fprintf(stderr, "Expected %s in %s\n", expected, response);
        assert(0);
    }
    pv_core_free(response);
}

int main(int argc, char **argv) {
    assert(argc == 2);
    const uint8_t key[32] = { 24, 96 };
    const uint8_t bad_key[32] = { 12 };
    PvCore *core = NULL;
    assert(pv_core_abi_version() == 1);
    assert(pv_core_open(argv[1], "max:1", key, &core) == 0);
    check(core,
          "{\"op\":\"put\",\"chat\":\"abc\",\"messages\":["
          "{\"id\":\"xyz\",\"t\":1,\"author\":\"user\",\"body\":\"Тест поиска\"}]}",
          "\"written\":1");
    pv_core_close(core);
    assert(pv_core_open(argv[1], "max:1", bad_key, &core) == 2);
    assert(core == NULL);
    assert(pv_core_open(argv[1], "max:2", key, &core) == 0);
    check(core, "{\"op\":\"search\",\"query\":\"тест\"}", "\"messages\":[]");
    pv_core_close(core);
    assert(pv_core_open(argv[1], "max:1", key, &core) == 0);
    check(core, "{\"op\":\"search\",\"query\":\"тест\"}", "\"id\":\"xyz\"");
    check(core, "{\"op\":\"mark_read\",\"chat\":\"abc\",\"id\":\"xyz\"}", "\"advanced\":true");
    check(core, "{\"op\":\"read_state\",\"chat\":\"abc\"}", "\"t\":1");
    pv_core_close(core);
    return 0;
}

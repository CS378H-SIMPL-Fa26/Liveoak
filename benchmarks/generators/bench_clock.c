#define _POSIX_C_SOURCE 200809L
#include <lua.h>
#include <lauxlib.h>
#include <time.h>

static int now_ns(lua_State *state)
{
    struct timespec time;
    if (clock_gettime(CLOCK_MONOTONIC, &time) != 0)
        return luaL_error(state, "clock_gettime failed");
    lua_pushinteger(state, (lua_Integer)time.tv_sec * 1000000000 + time.tv_nsec);
    return 1;
}

int luaopen_bench_clock(lua_State *state)
{
    static const luaL_Reg functions[] = {{"now_ns", now_ns}, {NULL, NULL}};
    luaL_newlib(state, functions);
    return 1;
}

local yield = coroutine.yield
local generators = {}
function generators.single(n)
    for i = 0, n - 1 do yield(i % 97) end
end
function generators.dispatch(n)
    for i = 0, n - 1, 8 do
        yield(i % 97)
        yield((i + 1) % 97)
        yield((i + 2) % 97)
        yield((i + 3) % 97)
        yield((i + 4) % 97)
        yield((i + 5) % 97)
        yield((i + 6) % 97)
        yield((i + 7) % 97)
    end
end
function generators.live_state(n, seed)
    local a, b, c, d = seed, seed + 1, seed + 2, seed + 3
    local e, f, g, h = seed + 4, seed + 5, seed + 6, seed + 7
    for _ = 1, n do
        yield((a + b + c + d + e + f + g + h) % 97)
        a, b = a + 1, b + 2
    end
end
function generators.nested(n)
    for outer = 0, n // 24 - 1 do
        for inner = 0, 95 do
            if (outer + inner) % 2 == 0 and inner % 4 < 2 then
                yield((outer * 13 + inner) % 97)
            end
        end
    end
end
local generator = assert(generators[arg[1]])
local now = require("bench_clock").now_ns
local function consume()
    local total = 0
    for batch = 0, 23 do
        local stream = coroutine.wrap(function() generator(60000, batch) end)
        for value in stream do total = total + value end
    end
    return total
end
for _ = 1, tonumber(arg[2]) do consume() end
for _ = 1, tonumber(arg[3]) do
    local start = now()
    local checksum = consume()
    local ns = now() - start
    print(string.format('{"ns":%d,"checksum":%d}', ns, checksum))
end

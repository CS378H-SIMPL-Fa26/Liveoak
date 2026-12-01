<?php
function single(int $n, int $seed): Generator {
    for ($i = 0; $i < $n; $i++) yield $i % 97;
}
function dispatch(int $n, int $seed): Generator {
    for ($i = 0; $i < $n; $i += 8) {
        yield $i % 97;
        yield ($i + 1) % 97;
        yield ($i + 2) % 97;
        yield ($i + 3) % 97;
        yield ($i + 4) % 97;
        yield ($i + 5) % 97;
        yield ($i + 6) % 97;
        yield ($i + 7) % 97;
    }
}
function live_state(int $n, int $seed): Generator {
    [$a, $b, $c, $d] = [$seed, $seed + 1, $seed + 2, $seed + 3];
    [$e, $f, $g, $h] = [$seed + 4, $seed + 5, $seed + 6, $seed + 7];
    for ($i = 0; $i < $n; $i++) {
        yield ($a + $b + $c + $d + $e + $f + $g + $h) % 97;
        $a++;
        $b += 2;
    }
}
function nested(int $n, int $seed): Generator {
    $outer_limit = intdiv($n, 24);
    for ($outer = 0; $outer < $outer_limit; $outer++) {
        for ($inner = 0; $inner < 96; $inner++) {
            if (($outer + $inner) % 2 === 0 && $inner % 4 < 2)
                yield ($outer * 13 + $inner) % 97;
        }
    }
}
function consume(string $generator): int {
    $total = 0;
    for ($batch = 0; $batch < 24; $batch++) {
        foreach ($generator(60000, $batch) as $value) $total += $value;
    }
    return $total;
}
[, $workload, $warmups, $samples] = $argv;
for ($i = 0; $i < (int)$warmups; $i++) consume($workload);
for ($i = 0; $i < (int)$samples; $i++) {
    $start = hrtime(true);
    $checksum = consume($workload);
    $ns = hrtime(true) - $start;
    echo json_encode(['ns' => $ns, 'checksum' => $checksum]), PHP_EOL;
}

using System.Diagnostics;
using System.Text.Json;

const int items = 60_000;
const int batches = 24;
string workload = args[0];
int warmup = int.Parse(args[1]);
int samples = int.Parse(args[2]);

for (int i = 0; i < warmup; i++)
    Consume(workload);
for (int i = 0; i < samples; i++)
{
    long start = Stopwatch.GetTimestamp();
    int checksum = Consume(workload);
    long ns = (long)(Stopwatch.GetElapsedTime(start).TotalSeconds * 1e9);
    Console.WriteLine(JsonSerializer.Serialize(new { ns, checksum }));
}

int Consume(string name)
{
    int total = 0;
    for (int batch = 0; batch < batches; batch++)
    {
        IEnumerable<int> stream = name switch
        {
            "single" => Single(items),
            "dispatch" => Dispatch(items),
            "nested" => Nested(items),
            "live_state" => LiveState(items, batch),
            _ => throw new ArgumentException(name)
        };
        foreach (int value in stream)
            total += value;
    }
    return total;
}

static IEnumerable<int> Single(int n)
{
    for (int i = 0; i < n; i++)
        yield return i % 97;
}

static IEnumerable<int> Dispatch(int n)
{
    for (int i = 0; i < n; i += 8)
    {
        yield return i % 97;
        yield return (i + 1) % 97;
        yield return (i + 2) % 97;
        yield return (i + 3) % 97;
        yield return (i + 4) % 97;
        yield return (i + 5) % 97;
        yield return (i + 6) % 97;
        yield return (i + 7) % 97;
    }
}

static IEnumerable<int> LiveState(int n, int seed)
{
    int a = seed, b = seed + 1, c = seed + 2, d = seed + 3;
    int e = seed + 4, f = seed + 5, g = seed + 6, h = seed + 7;
    for (int i = 0; i < n; i++)
    {
        yield return (a + b + c + d + e + f + g + h) % 97;
        a++;
        b += 2;
    }
}

static IEnumerable<int> Nested(int n)
{
    for (int outer = 0; outer < n / 24; outer++)
    {
        for (int inner = 0; inner < 96; inner++)
        {
            if ((outer + inner) % 2 == 0)
            {
                if (inner % 4 < 2)
                    yield return (outer * 13 + inner) % 97;
            }
        }
    }
}

require "json"

def single(n, _seed)
  Enumerator.new do |stream|
    n.times { |i| stream << (i % 97) }
  end
end

def dispatch(n, _seed)
  Enumerator.new do |stream|
    0.step(n - 1, 8) do |i|
      stream << (i % 97)
      stream << ((i + 1) % 97)
      stream << ((i + 2) % 97)
      stream << ((i + 3) % 97)
      stream << ((i + 4) % 97)
      stream << ((i + 5) % 97)
      stream << ((i + 6) % 97)
      stream << ((i + 7) % 97)
    end
  end
end

def live_state(n, seed)
  Enumerator.new do |stream|
    a, b, c, d = seed, seed + 1, seed + 2, seed + 3
    e, f, g, h = seed + 4, seed + 5, seed + 6, seed + 7
    n.times do
      stream << ((a + b + c + d + e + f + g + h) % 97)
      a += 1
      b += 2
    end
  end
end

def nested(n, _seed)
  Enumerator.new do |stream|
    (n / 24).times do |outer|
      96.times do |inner|
        if (outer + inner).even? && inner % 4 < 2
          stream << ((outer * 13 + inner) % 97)
        end
      end
    end
  end
end

def consume(generator)
  total = 0
  24.times do |batch|
    stream = generator.call(60_000, batch)
    loop { total += stream.next }
  end
  total
end

name, warmups, samples = ARGV
generator = method(name)
Integer(warmups).times { consume(generator) }
Integer(samples).times do
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)
  checksum = consume(generator)
  ns = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond) - start
  puts JSON.generate(ns: ns, checksum: checksum)
end

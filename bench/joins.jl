# Joins against DataFrames.jl, 10^4 to 10^6 rows.
using BenchmarkTools, StableRNGs, TableOps
import Random: shuffle
import DataFrames

function ms(f)
    b = @benchmark $f() seconds = 1
    string(round(minimum(b.times) / 1e6; digits = 2), " ms, ",
        round(b.memory / 1e6; digits = 1), " MB")
end

rng = StableRNG(1)
for n in (10^4, 10^5, 10^6)
    m = n ÷ 10
    println("left $n rows, right $m rows")
    ids = shuffle(rng, collect(1:m))
    keys = (dense = (rand(rng, 1:m, n), ids),
            sparse = (rand(rng, 1:m, n) .* 1_000_003, ids .* 1_000_003),
            text = ("k" .* string.(rand(rng, 1:m, n)), "k" .* string.(ids)))
    for (kind, (lk, rk)) in pairs(keys)
        x = (k = lk, v = randn(rng, n))
        y = (k = rk, w = randn(rng, m))
        tx, ty = Table(x), Table(y)
        dx, dy = DataFrames.DataFrame(x), DataFrames.DataFrame(y)
        println("  keys: ", kind)
        for (name, f, g) in (
                ("left_join", () -> left_join(tx, ty; by = :k),
                    () -> DataFrames.leftjoin(dx, dy; on = :k)),
                ("inner_join", () -> inner_join(tx, ty; by = :k),
                    () -> DataFrames.innerjoin(dx, dy; on = :k)),
                ("semi_join", () -> semi_join(tx, ty; by = :k),
                    () -> DataFrames.semijoin(dx, dy; on = :k)))
            println("    ", rpad(name, 11), "TableOps ", rpad(ms(f), 22),
                "DataFrames ", ms(g))
        end
    end
    x = (a = rand(rng, 1:100, n), b = rand(rng, 1:m, n), v = randn(rng, n))
    y = (a = repeat(1:100, inner = m ÷ 100), b = repeat(1:(m ÷ 100), 100),
         w = randn(rng, m))
    tx, ty = Table(x), Table(y)
    dx, dy = DataFrames.DataFrame(x), DataFrames.DataFrame(y)
    println("  keys: two integer columns")
    println("    ", rpad("left_join", 11), "TableOps ",
        rpad(ms(() -> left_join(tx, ty; by = [:a, :b])), 22), "DataFrames ",
        ms(() -> DataFrames.leftjoin(dx, dy; on = [:a, :b])))
end

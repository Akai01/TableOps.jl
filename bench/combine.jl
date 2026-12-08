# Combining tables against DataFrames.jl, 10^4 to 10^6 rows.
using BenchmarkTools, StableRNGs, TableOps
import DataFrames

function ms(f)
    b = @benchmark $f() seconds = 1
    string(round(minimum(b.times) / 1e6; digits = 2), " ms, ",
        round(b.memory / 1e6; digits = 1), " MB")
end

rng = StableRNG(1)
for n in (10^4, 10^5, 10^6)
    println("two tables of $n rows")
    mk() = (i = rand(rng, 1:n, n), x = randn(rng, n), s = "k" .* string.(rand(rng, 1:n, n)))
    x, y = mk(), mk()
    tx, ty = Table(x), Table(y)
    dx, dy = DataFrames.DataFrame(x), DataFrames.DataFrame(y)
    w = (w = randn(rng, n), z = rand(rng, Bool, n))
    tw, dw = Table(w), DataFrames.DataFrame(w)
    xo = (i = x.i, extra = x.x)
    to, do_ = Table(xo), DataFrames.DataFrame(xo)
    for (name, f, g) in (
            ("bind_rows", () -> bind_rows(tx, ty),
                () -> vcat(dx, dy)),
            ("bind_rows, other columns", () -> bind_rows(tx, to),
                () -> vcat(dx, do_; cols = :union)),
            ("bind_rows, id", () -> bind_rows(tx, ty; id = :src),
                () -> vcat(dx, dy; source = :src => ["1", "2"])),
            ("bind_cols", () -> bind_cols(tx, tw),
                () -> hcat(dx, dw)),
            ("union", () -> union(tx, ty),
                () -> unique(vcat(dx, dy))),
            ("intersect", () -> intersect(tx, ty),
                () -> unique(DataFrames.semijoin(dx, dy; on = DataFrames.names(dx)))),
            ("setdiff", () -> setdiff(tx, ty),
                () -> unique(DataFrames.antijoin(dx, dy; on = DataFrames.names(dx)))))
        println("  ", rpad(name, 26), "TableOps ", rpad(ms(f), 22), "DataFrames ", ms(g))
    end
end

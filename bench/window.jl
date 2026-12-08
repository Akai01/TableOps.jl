# Rolling windows: time and allocation, 10^4 to 10^6 rows.
using BenchmarkTools, StableRNGs, TableOps

rng = StableRNG(1)
for n in (10^4, 10^5, 10^6), k in (5, 100, 5000)
    k <= n || continue
    x = randn(rng, n)
    xi = rand(rng, 1:100, n)
    println("n = $n, k = $k")
    for (name, f, v) in (("rolling_sum Float64", rolling_sum, x),
            ("rolling_sum Int", rolling_sum, xi), ("rolling_mean", rolling_mean, x),
            ("rolling_min", rolling_min, x), ("rolling_max", rolling_max, x),
            ("rolling_var", rolling_var, x), ("rolling_std", rolling_std, x))
        b = @benchmark $f($v, $k) seconds = 1
        println("  ", rpad(name, 20), round(minimum(b.times) / 1e6; digits = 2), " ms, ",
            round(b.memory / 1e6; digits = 2), " MB")
    end
    if n <= 10^5
        b = @benchmark rolling(sum, $x, $k) seconds = 1
        println("  ", rpad("rolling(sum)", 20), round(minimum(b.times) / 1e6; digits = 2),
            " ms, ", round(b.memory / 1e6; digits = 2), " MB")
    end
end

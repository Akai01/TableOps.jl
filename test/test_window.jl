using Test, TableOps, StableRNGs
using Statistics, Dates
isdefined(@__MODULE__, :same_table) || include("checks.jl")
isdefined(@__MODULE__, :um) || (um(T) = Union{Missing,T})

if !isdefined(@__MODULE__, :ZeroBased)
    struct ZeroBased <: AbstractVector{Int}
        n::Int
    end
    Base.size(z::ZeroBased) = (z.n,)
    Base.axes(z::ZeroBased) = (0:z.n - 1,)
    Base.getindex(z::ZeroBased, i::Int) = i
end

# The direct computation: f on every window.
function wref(f, x, k; partial = false)
    out = Any[]
    for i in eachindex(x)
        i < k && !partial ? push!(out, missing) :
            push!(out, f(x[max(i - k + 1, 1):i]))
    end
    out
end

# Exact sum of a window, rounded once.
bsum(w) = Float64(sum(BigFloat.(w)))

# Exact two-pass variance in 300 bits, rounded once.
function bvar(w)
    setprecision(BigFloat, 300) do
        b = BigFloat.(w)
        mu = sum(b) / length(b)
        Float64(sum((b .- mu) .^ 2) / (length(b) - 1))
    end
end

relerr(a, b) = b == 0 ? abs(a) : abs(a - b) / abs(b)

# The argument checks every rolling_* function shares.
function check_arguments(f)
    name = String(nameof(f))
    x = [1.0, 2.0, 3.0]
    for k in (1.5, 2.0, "a", true, missing, nothing, 1im)
        @test msg(() -> f(x, k)) == "$name: k must be an integer. Got " *
            "$(repr(k)). Write $name(x, 3) for a window of three rows."
    end
    for k in (0, -1, -100, big(0))
        @test msg(() -> f(x, k)) == "$name: k must be at least 1. Got $k. " *
            "A window holds the k rows that end at the current row; " *
            "k = 1 is the row alone."
    end
    @test msg(() -> f(5, 2)) == "$name: x must be a vector. Got 5. " *
        "Pass a column, for example $name(t.x, 3)."
    @test msg(() -> f((a = 1,), 2)) == "$name: x must be a vector. Got (a = 1,). " *
        "Pass a column, for example $name(t.x, 3)."
    for p in (1, "yes", missing, nothing)
        @test msg(() -> f(x, 2; partial = p)) == "$name: partial must be true or " *
            "false. Got $(repr(p)). Write partial = true to also get the first " *
            "k - 1 rows from shorter windows."
    end
    @test_throws ArgumentError f(x, 0)
    @test msg(() -> f(Table(; a = [1]), 2)) isa String
    @test msg(() -> f(ZeroBased(3), 2)) == "$name: x must be indexed from 1. " *
        "Got axes (0:2,). Pass collect(x) to get a vector indexed from 1."
    # a huge k is the same as a k above the length
    @test isequal(f([1, 2], big(10)^30), [missing, missing])
    @test !any(ismissing, f([1, 2], typemax(Int); partial = true))
    @test isequal(f([1, 2], UInt8(2))[1], missing)
end

# Only fixed-size numbers; others name rolling.
function check_numbers_only(f)
    name = String(nameof(f))
    @test msg(() -> f(["a", "b"], 2)) == "$name: x must hold numbers of one " *
        "fixed-size type. Got element type String. Convert the column first, or " *
        "use rolling(f, x, k) with a function of your own, which takes any type."
    @test msg(() -> f(Any[1, 2.5], 2)) ==
        "$name: x must hold numbers of one fixed-size type. Got element type Any. " *
        "Convert the column first, or use rolling(f, x, k) with a function of your " *
        "own, which takes any type."
    @test msg(() -> f(BigInt[1, 2], 2)) isa String
    @test msg(() -> f(Int128[1, 2], 2)) isa String
    @test msg(() -> f(ComplexF64[1, 2], 2)) isa String
    @test msg(() -> f(Union{Int,Float64}[1, 2.5], 2)) isa String
    @test msg(() -> f(Rational{Int}[1, 2], 2)) isa String
end

@testset "rolling_sum and rolling_mean: arguments" begin
    for f in (rolling_sum, rolling_mean)
        check_arguments(f)
        check_numbers_only(f)
    end
    @test rolling_sum([1, 2], typemax(Int); partial = true) == [1, 3]
end

@testset "rolling_sum and rolling_mean: integers" begin
    x = [1, 2, 3, 4, 5]
    @test isequal(rolling_sum(x, 3), [missing, missing, 6, 9, 12])
    @test eltype(rolling_sum(x, 3)) == um(Int)
    @test rolling_sum(x, 3; partial = true) == [1, 3, 6, 9, 12]
    @test eltype(rolling_sum(x, 3; partial = true)) == Int
    @test rolling_sum(x, 1) == x && eltype(rolling_sum(x, 1; partial = true)) == Int
    @test isequal(rolling_sum(x, 1), x) && eltype(rolling_sum(x, 1)) == um(Int)
    @test rolling_sum(x, 5)[5] == 15 && isequal(rolling_sum(x, 5)[1:4], fill(missing, 4))
    # a k above the length: no window is full
    @test isequal(rolling_sum(x, 6), fill(missing, 5))
    @test rolling_sum(x, 6; partial = true) == [1, 3, 6, 10, 15]
    @test isequal(rolling_sum(x, 99), fill(missing, 5))
    # one row, no rows
    @test isequal(rolling_sum([7], 2), [missing]) &&
        rolling_sum([7], 2; partial = true) == [7]
    @test rolling_sum([7], 1) == [7]
    @test rolling_sum(Int[], 3) == um(Int)[] && eltype(rolling_sum(Int[], 3)) == um(Int)
    @test rolling_sum(Int[], 3; partial = true) == Int[]
    @test eltype(rolling_sum(Int[], 3; partial = true)) == Int
    # missing in a window propagates, partial or not
    m = [1, missing, 3, 4, 5, 6]
    @test isequal(rolling_sum(m, 2), [missing, missing, missing, 7, 9, 11])
    @test isequal(rolling_sum(m, 2; partial = true), [1, missing, missing, 7, 9, 11])
    @test isequal(rolling_sum(m, 3), wref(sum, m, 3))
    @test isequal(rolling_sum(m, 3; partial = true), wref(sum, m, 3; partial = true))
    @test eltype(rolling_sum(m, 2; partial = true)) == um(Int)
    @test isequal(rolling_sum([missing, missing, missing], 2), fill(missing, 3))
    @test eltype(rolling_sum([missing, missing, missing], 2)) == Missing
    @test eltype(rolling_sum(Missing[], 2)) == Missing
    @test eltype(rolling_mean([missing, missing], 2; partial = true)) == Missing
    # the value leaves and sums are exact again
    @test isequal(rolling_sum([5, missing, 1, 1, 1], 2), [missing, missing, missing, 2, 2])
    # element types
    @test eltype(rolling_sum(Int8[1, 2, 3], 2; partial = true)) == Int
    @test rolling_sum(Int8[100, 100, 100], 3; partial = true) == [100, 200, 300]
    @test eltype(rolling_sum(UInt8[1, 2, 3], 2; partial = true)) == UInt
    @test eltype(rolling_sum(UInt64[1, 2], 2; partial = true)) == UInt64
    @test eltype(rolling_sum(Int32[1, 2], 2; partial = true)) == Int
    r = rolling_sum([true, false, true, true], 2; partial = true)
    @test r == [1, 1, 1, 2] && eltype(r) == Int
    @test eltype(rolling_sum(um(Bool)[true, missing], 2; partial = true)) == um(Int)
    # a view, a range and a vector of another array type
    @test rolling_sum(view([1, 2, 3, 4], 2:4), 2; partial = true) == [2, 5, 7]
    @test rolling_sum(1:4, 2; partial = true) == [1, 3, 5, 7]
    # exact beyond Float64, and no wrapping
    big = typemax(Int) - 1
    @test rolling_sum([big, -big, big, 1], 2; partial = true) == [big, 0, 0, big + 1]
    @test msg(() -> rolling_sum([typemax(Int), 1], 2)) ==
        "rolling_sum: a window sum does not fit in Int64. Got the window ending at row " *
        "2 sums to 9223372036854775808. Convert the column first, for example " *
        "rolling_sum(Float64.(x), k)."
    @test msg(() -> rolling_sum([typemin(Int), -1, 5], 2)) ==
        "rolling_sum: a window sum does not fit in Int64. Got the window ending at row " *
        "2 sums to -9223372036854775809. Convert the column first, for example " *
        "rolling_sum(Float64.(x), k)."
    @test msg(() -> rolling_sum(UInt64[typemax(UInt64), 1], 2)) ==
        "rolling_sum: a window sum does not fit in UInt64. Got the window ending at " *
        "row 2 sums to 18446744073709551616. Convert the column first, for example " *
        "rolling_sum(Float64.(x), k)."
    @test msg(() -> rolling_sum([typemax(Int), 1], 2; partial = true)) isa String
    # a row that is missing anyway cannot overflow
    @test isequal(rolling_sum([typemax(Int), 1, -5], 3),
                  [missing, missing, typemax(Int) - 4])
    # mean
    @test isequal(rolling_mean(x, 2), [missing, 1.5, 2.5, 3.5, 4.5])
    @test eltype(rolling_mean(x, 2)) == um(Float64)
    @test rolling_mean(x, 3; partial = true) == [1.0, 1.5, 2.0, 3.0, 4.0]
    @test eltype(rolling_mean(x, 3; partial = true)) == Float64
    @test rolling_mean([typemax(Int), typemax(Int)], 2; partial = true) ==
        [Float64(typemax(Int)), Float64(typemax(Int))]
    @test eltype(rolling_mean(Int8[1, 2], 2; partial = true)) == Float64
    @test eltype(rolling_mean([true, false], 2; partial = true)) == Float64
    @test rolling_mean([true, false, true], 2; partial = true) == [1.0, 0.5, 0.5]
    @test isequal(rolling_mean(m, 2; partial = true),
                  [1.0, missing, missing, 3.5, 4.5, 5.5])
    @test isequal(rolling_mean(x, 9), fill(missing, 5))
    @test eltype(rolling_mean(Int[], 2; partial = true)) == Float64
    rng = StableRNG(11)
    for n in (0, 1, 2, 7, 60), k in (1, 2, 3, 10, 100), partial in (false, true)
        v = rand(rng, -20:20, n)
        @test isequal(rolling_sum(v, k; partial), wref(sum, v, k; partial))
        @test isequal(rolling_mean(v, k; partial),
                      wref(w -> sum(w) / length(w), v, k; partial))
        mv = um(Int)[rand(rng) < 0.2 ? missing : rand(rng, -20:20) for _ in 1:n]
        @test isequal(rolling_sum(mv, k; partial), wref(sum, mv, k; partial))
    end
end

@testset "rolling_sum and rolling_mean: floats" begin
    x = [1.5, 2.5, 3.5, 4.5]
    @test isequal(rolling_sum(x, 2), [missing, 4.0, 6.0, 8.0])
    @test eltype(rolling_sum(x, 2)) == um(Float64)
    @test rolling_sum(x, 2; partial = true) == [1.5, 4.0, 6.0, 8.0]
    @test eltype(rolling_sum(x, 2; partial = true)) == Float64
    @test eltype(rolling_sum(Float32[1, 2], 2; partial = true)) == Float32
    @test eltype(rolling_sum(Float16[1, 2], 2; partial = true)) == Float16
    @test eltype(rolling_mean(Float32[1, 2], 2; partial = true)) == Float32
    @test rolling_mean(Float32[1, 2, 6], 2; partial = true) == Float32[1, 1.5, 4]
    @test eltype(rolling_mean(Float16[1, 2], 2)) == um(Float16)
    @test isequal(rolling_mean(x, 2), [missing, 2.0, 3.0, 4.0])
    @test isequal(rolling_sum([1.0, missing, 3.0, 4.0], 2),
                  [missing, missing, missing, 7.0])
    @test eltype(rolling_sum(um(Float64)[1.0, 2.0], 2; partial = true)) == um(Float64)
    @test eltype(rolling_sum([missing, 1.0], 2)) == um(Float64)
    # exact again after a large value leaves
    y = [1.0, 1e16, 1.0, 1.0, 1.0, 1.0, 1e16, 1.0, 1.0, 1.0]
    want = [bsum(y[max(i - 2, 1):i]) for i in eachindex(y)]
    @test rolling_sum(y, 3; partial = true) == want
    @test rolling_sum(y, 3; partial = true)[[5, 6, 10]] == [3.0, 3.0, 3.0]
    yn = 1e16 .* [1.0, -1.0, 1.0, -1.0, 1.0, -1.0] .+ [0.5, 0.25, 0.125, 1.0, 2.0, 4.0]
    @test rolling_sum(yn, 2; partial = true) == [bsum(yn[max(i - 1, 1):i]) for i in 1:6]
    # many magnitudes, against the exact sum
    rng = StableRNG(5)
    for k in (2, 3, 7, 50)
        v = [rand(rng, [-1, 1]) * rand(rng) * 10.0^rand(rng, -3:14) for _ in 1:3000]
        r = rolling_sum(v, k; partial = true)
        bad = 0
        for i in eachindex(v)
            w = v[max(i - k + 1, 1):i]
            abs(r[i] - bsum(w)) <= 4 * eps() * sum(abs, w) || (bad += 1)
        end
        @test bad == 0
    end
    # a huge value that has left leaves no residue
    @test isequal(rolling_sum([1e30, 1.0, 1e-20, 0.0, 0.0], 3)[5], 1e-20)
    @test isequal(rolling_mean([1e30, 1.0, 1e-20, 0.0, 0.0], 3)[5], 1e-20 / 3)
    h = [1e16, 1.0, 1e-3, 2e-3, 3e-3]
    @test abs(rolling_sum(h, 3)[5] - bsum(h[3:5])) <= 4 * eps() * sum(abs, h[3:5])
    @test abs(rolling_mean(h, 3)[5] - bsum(h[3:5]) / 3) <= 4 * eps() * sum(abs, h[3:5]) / 3
    # many magnitudes: sum and mean within 4 eps of sum|w|
    for R in (8, 12, 16, 30), seed in 1:6
        rng = StableRNG(100R + seed)
        k = rand(rng, 2:8)
        v = [rand(rng, (-1, 1)) * rand(rng) * 10.0^rand(rng, -R:R) for _ in 1:200]
        rs, rm = rolling_sum(v, k), rolling_mean(v, k)
        bad = 0
        setprecision(BigFloat, 1024) do
            for i in k:200
                w = v[i - k + 1:i]
                ex = sum(BigFloat.(w))
                tol = 4 * eps() * sum(abs, w)
                abs(BigFloat(rs[i]) - ex) <= tol || (bad += 1)
                abs(BigFloat(rm[i]) - ex / k) <= tol / k || (bad += 1)
            end
        end
        @test bad == 0
    end
    # a window sum of zero is 0.0, never -0.0
    @test rolling_sum([-0.0, -0.0], 2)[2] === 0.0
    # Inf, -Inf and NaN, in the window and after
    z = [1.0, Inf, 2.0, 3.0, 4.0, -Inf, 5.0, 6.0, 7.0, NaN, 8.0, 9.0, 10.0, Inf, -Inf, 1.0]
    for k in (1, 2, 3)
        @test isequal(rolling_sum(z, k), wref(sum, z, k))
        @test isequal(rolling_sum(z, k; partial = true), wref(sum, z, k; partial = true))
        @test isequal(rolling_mean(z, k), wref(w -> sum(w) / length(w), z, k))
    end
    @test isequal(rolling_sum([Inf, 1.0, 2.0, 3.0], 2), [missing, Inf, 3.0, 5.0])
    @test isequal(rolling_sum([Inf, -Inf, 1.0, 2.0], 2), [missing, NaN, -Inf, 3.0])
    @test isequal(rolling_sum([NaN, 1.0, 2.0], 2), [missing, NaN, 3.0])
    @test isequal(rolling_sum([1.0, NaN, missing, 2.0, 3.0], 2),
                  [missing, NaN, missing, missing, 5.0])
    @test isequal(rolling_mean([-Inf, 1.0, 2.0], 2), [missing, -Inf, 1.5])
    # a brief overflow does not leak into later windows
    o = [1e308, 1e308, -1e308, 1.0, 2.0, 3.0]
    r = rolling_sum(o, 3)
    @test isequal(r[1:2], [missing, missing]) && !isnan(r[3]) && r[3] >= 1e308
    @test r[4] == 1.0 && r[5] == 1e308 * -1 + 3.0 && r[6] == 6.0
    r = rolling_sum([1e308, 1e308, 1e308, 1.0, 1.0, 1.0], 2)
    @test isequal(r, [missing, Inf, Inf, 1e308 + 1, 2.0, 2.0])
    # Float32 sums in double precision, then round once
    f32 = Float32[16777216, 1, 1, 1, 16777216, -16777216]
    @test rolling_sum(f32, 3; partial = true) ==
        Float32[bsum(Float64.(f32[max(i - 2, 1):i])) for i in 1:6]
    # a sum of zeros is zero, whatever its sign
    z0 = rolling_sum([-0.0, -0.0, 0.0], 2)
    @test isequal(z0, [missing, 0.0, 0.0]) && z0[2] === 0.0 && z0[3] === 0.0
    # a partial sum that overflows, an exact sum that does not
    fm = floatmax()
    ov = [fm, fm, -fm, 1.0, fm, fm, -fm, -fm]
    @test isequal(rolling_sum(ov, 3), [missing, missing, fm, 1.0, 1.0, Inf, fm, -fm])
    @test rolling_sum([fm, fm, fm, -fm, -fm, -fm], 6)[6] === 0.0
    @test rolling_sum([fm, fm, fm], 3)[3] === Inf
    @test rolling_sum([-fm, -fm, -fm, 1.0], 3)[3] === -Inf
    @test rolling_mean([fm, fm, -fm], 3)[3] === fm / 3
    let rng = StableRNG(4), n = 300, k = 245
        x = [rand(rng, (-1, 1)) * (rand(rng) < 0.3 ? 4e307 * rand(rng) :
             10.0^rand(rng, -20:20)) for _ in 1:n]
        r = rolling_sum(x, k; partial = true)
        @test count(i -> isinf(r[i]) && isfinite(bsum(x[max(i - k + 1, 1):i])), 1:n) == 0
    end
    # a long series: the error does not grow with the length
    rng = StableRNG(6)
    v = randn(rng, 20000) .* 0.001
    v[1:500:end] .= 1e15 .* rand(rng, [-1.0, 1.0], length(1:500:20000))
    r = rolling_sum(v, 20; partial = true)
    quiet = [i for i in 20:20000 if sum(abs, v[i - 19:i]) < 1.0]
    @test length(quiet) > 15000
    @test all(i -> abs(r[i] - bsum(v[i - 19:i])) <= 1e-13 * sum(abs, v[i - 19:i]) +
        4 * eps() * abs(bsum(v[i - 19:i])), quiet)
    # a periodic series that sums to zero costs O(n), not O(n k)
    let n = 5000, k = 200
        grid = (0.1, 0.2, -0.3, 0.7, -0.7, 0.05, -0.05, 0.0)
        sf = [0.0821, -0.0453, 0.1012, 0.0377, -0.1264, 0.0689, 0.0931, -0.0715,
              -0.1143, 0.0568, 0.0246, -0.1063]
        sf .-= sum(sf) / 12
        for x in ([grid[mod1(i, 8)] for i in 1:n], [sf[mod1(i, 12)] for i in 1:n],
                  sin.(2pi .* (1:n) ./ 24), 1e-3 .* randn(rng, n))
            st = TableOps._SumF(k)
            r = TableOps._slide(st, x, k, true, TableOps._ESum{Float64}(), Float64)
            @test st.nref <= n / k + 5
            @test all(i -> abs(r[i] - bsum(x[max(i - k + 1, 1):i])) <=
                2 * eps() * sum(abs, x[max(i - k + 1, 1):i]), 1:n)
        end
    end
    # random: against the direct sum, within a bound
    for n in (0, 1, 5, 40), k in (1, 2, 3, 10, 100), partial in (false, true)
        v = randn(rng, n)
        r = rolling_sum(v, k; partial)
        d = wref(sum, v, k; partial)
        @test length(r) == n
        @test all(i -> ismissing(d[i]) ? ismissing(r[i]) :
            abs(r[i] - d[i]) <= 8 * eps() * sum(abs, v[max(i - k + 1, 1):i]), 1:n)
    end
end

@testset "rolling_min and rolling_max" begin
    for f in (rolling_min, rolling_max)
        check_arguments(f)
        name = String(nameof(f))
        @test msg(() -> f(ComplexF64[1, 2], 2)) == "$name: the values have no order. " *
            "Got element type ComplexF64. Use rolling(f, x, k) with a function of " *
            "your own, or convert the column to numbers, strings or dates."
        @test msg(() -> f(Any[1, 2], 2)) == "$name: the values have no order. " *
            "Got element type Any. Use rolling(f, x, k) with a function of " *
            "your own, or convert the column to numbers, strings or dates."
    end
    x = [3, 1, 4, 1, 5, 9, 2, 6]
    @test isequal(rolling_min(x, 3), [missing, missing, 1, 1, 1, 1, 2, 2])
    @test isequal(rolling_max(x, 3), [missing, missing, 4, 4, 5, 9, 9, 9])
    @test rolling_min(x, 3; partial = true) == [3, 1, 1, 1, 1, 1, 2, 2]
    @test rolling_max(x, 2; partial = true) == [3, 3, 4, 4, 5, 9, 9, 6]
    @test eltype(rolling_min(x, 3)) == um(Int) &&
        eltype(rolling_max(x, 3; partial = true)) == Int
    @test rolling_max(x, 1; partial = true) == x
    @test isequal(rolling_max(x, 20), fill(missing, 8))
    @test rolling_max(x, 20; partial = true) == [3, 3, 4, 4, 5, 9, 9, 9]
    @test rolling_min(Int[], 2; partial = true) == Int[] &&
        eltype(rolling_min(Int[], 2)) == um(Int)
    @test rolling_min([4], 1) == [4] && isequal(rolling_max([4], 2), [missing])
    # missing propagates; the window recovers after it leaves
    m = [3, missing, 4, 1, 5, 9]
    @test isequal(rolling_min(m, 2), [missing, missing, missing, 1, 1, 5])
    @test isequal(rolling_max(m, 2; partial = true), [3, missing, missing, 4, 5, 9])
    @test isequal(rolling_min(m, 3), wref(minimum, m, 3))
    @test eltype(rolling_min(m, 2; partial = true)) == um(Int)
    @test eltype(rolling_max([missing, missing], 2)) == Missing
    @test eltype(rolling_max(Missing[], 2)) == Missing
    # NaN gives NaN, as minimum does, then recovers
    f = [1.0, NaN, 3.0, 2.0, 5.0, 4.0]
    @test isequal(rolling_max(f, 2), [missing, NaN, NaN, 3.0, 5.0, 5.0])
    @test isequal(rolling_min(f, 2), [missing, NaN, NaN, 2.0, 2.0, 4.0])
    @test isequal(rolling_min(f, 2; partial = true), wref(minimum, f, 2; partial = true))
    @test isequal(rolling_max([NaN, NaN, 1.0], 2; partial = true), [NaN, NaN, NaN])
    @test isequal(rolling_max([NaN, 1.0, 2.0], 2), [missing, NaN, 2.0])
    @test isequal(rolling_max([NaN, missing, 2.0, 3.0], 2),
                  [missing, missing, missing, 3.0])
    @test isequal(rolling_max([Inf, 1.0, -Inf, 2.0], 2), [missing, Inf, 1.0, 2.0])
    @test isequal(rolling_min([Inf, 1.0, -Inf, 2.0], 2), [missing, 1.0, -Inf, -Inf])
    # -0.0 is smaller than 0.0, as minimum and maximum say
    z = [0.0, -0.0, 0.0, -0.0, -0.0, 0.0]
    for k in (1, 2, 3)
        @test isequal(rolling_max(z, k; partial = true),
                      wref(maximum, z, k; partial = true))
        @test isequal(rolling_min(z, k; partial = true),
                      wref(minimum, z, k; partial = true))
    end
    # any type with an order
    s = ["pear", "apple", "fig", "kiwi", "date"]
    @test isequal(rolling_min(s, 2), [missing, "apple", "apple", "fig", "date"])
    @test rolling_max(s, 3; partial = true) == ["pear", "pear", "pear", "kiwi", "kiwi"]
    @test eltype(rolling_max(s, 3; partial = true)) == String
    d = Date(2024, 1, 1) .+ Day.([5, 2, 9, 1, 7])
    @test rolling_min(d, 2; partial = true) == d[[1, 2, 2, 4, 4]]
    @test eltype(rolling_max(d, 2)) == um(Date)
    @test rolling_max(Float32[1, 5, 2], 2; partial = true) == Float32[1, 5, 5]
    @test eltype(rolling_max(Float32[1, 5, 2], 2; partial = true)) == Float32
    @test rolling_max([true, false, false], 2; partial = true) == [true, true, false]
    @test rolling_min(UInt8[5, 3, 4], 2; partial = true) == UInt8[5, 3, 3]
    @test rolling_max(view([1, 5, 2, 8], 2:4), 2; partial = true) == [5, 5, 8]
    # ties and many equal values keep the window exact
    @test rolling_max(fill(2, 6), 3; partial = true) == fill(2, 6)
    @test rolling_min([1, 2, 3, 4, 5, 6], 3; partial = true) == [1, 1, 1, 2, 3, 4]
    @test rolling_max([6, 5, 4, 3, 2, 1], 3; partial = true) == [6, 6, 6, 5, 4, 3]
    # against minimum and maximum on random data
    rng = StableRNG(21)
    for n in (0, 1, 2, 9, 80), k in (1, 2, 3, 7, 100), partial in (false, true)
        v = rand(rng, -5:5, n)
        @test isequal(rolling_min(v, k; partial), wref(minimum, v, k; partial))
        @test isequal(rolling_max(v, k; partial), wref(maximum, v, k; partial))
        mv = um(Int)[rand(rng) < 0.15 ? missing : rand(rng, -5:5) for _ in 1:n]
        @test isequal(rolling_min(mv, k; partial), wref(minimum, mv, k; partial))
        @test isequal(rolling_max(mv, k; partial), wref(maximum, mv, k; partial))
        pool = [-0.0, 0.0, 1.0, -1.0, NaN, Inf, -Inf]
        pv = [pool[rand(rng, 1:7)] for _ in 1:n]
        @test isequal(rolling_min(pv, k; partial), wref(minimum, pv, k; partial))
        @test isequal(rolling_max(pv, k; partial), wref(maximum, pv, k; partial))
        mp = um(Float64)[rand(rng) < 0.1 ? missing : pool[rand(rng, 1:7)] for _ in 1:n]
        @test isequal(rolling_min(mp, k; partial), wref(minimum, mp, k; partial))
        @test isequal(rolling_max(mp, k; partial), wref(maximum, mp, k; partial))
    end
end

# Relative error against the exact variance of every window.
function maxvarerr(x, k; partial = false, std = false)
    r = (std ? rolling_std : rolling_var)(x, k; partial)
    worst = 0.0
    for i in eachindex(x)
        (i < k && !partial) && continue
        w = x[max(i - k + 1, 1):i]
        length(w) < 2 && continue
        want = bvar(w)
        std && (want = sqrt(want))
        worst = max(worst, relerr(r[i], want))
    end
    worst
end

@testset "rolling_var and rolling_std" begin
    for f in (rolling_var, rolling_std)
        check_arguments(f)
        check_numbers_only(f)
    end
    x = [1.0, 2.0, 4.0, 8.0, 16.0]
    @test isequal(rolling_var(x, 2), [missing, 0.5, 2.0, 8.0, 32.0])
    @test isequal(rolling_std(x, 2), [missing, sqrt(0.5), sqrt(2.0), sqrt(8.0), sqrt(32.0)])
    @test eltype(rolling_var(x, 2)) == um(Float64) &&
        eltype(rolling_std(x, 2)) == um(Float64)
    @test eltype(rolling_var(x, 2; partial = true)) == Float64
    # a window of one row has no variance: NaN, as var([5.0])
    @test isequal(rolling_var(x, 1), fill(NaN, 5)) &&
        isequal(rolling_std(x, 1), fill(NaN, 5))
    @test isequal(rolling_var(x, 3; partial = true)[1:2], [NaN, 0.5])
    @test isequal(rolling_var([7.0], 2; partial = true), [NaN])
    @test isequal(rolling_var([7.0], 2), [missing])
    @test isequal(rolling_var(Float64[], 2), um(Float64)[]) &&
        eltype(rolling_var(Float64[], 2)) == um(Float64)
    @test eltype(rolling_std(Float64[], 2; partial = true)) == Float64
    @test isequal(rolling_var(x, 9), fill(missing, 5))
    # integers, Bool and other floats
    @test rolling_var([1, 3, 5, 9], 2; partial = true)[2:4] == [2.0, 2.0, 8.0]
    @test eltype(rolling_var([1, 3], 2; partial = true)) == Float64
    @test eltype(rolling_var(Int8[1, 3], 2; partial = true)) == Float64
    @test eltype(rolling_std([true, false], 2; partial = true)) == Float64
    @test rolling_var([true, false, true], 2; partial = true)[2:3] == [0.5, 0.5]
    @test eltype(rolling_var(Float32[1, 3], 2; partial = true)) == Float32
    @test rolling_var(Float32[1, 3, 6], 2; partial = true)[2:3] == Float32[2, 4.5]
    @test eltype(rolling_std(Float16[1, 3], 2)) == um(Float16)
    @test rolling_var(UInt8[200, 250, 255], 2; partial = true)[2:3] == [1250.0, 12.5]
    # missing, NaN and Inf in a window
    m = [1.0, missing, 3.0, 5.0, 8.0, 9.0]
    @test isequal(rolling_var(m, 2), [missing, missing, missing, 2.0, 4.5, 0.5])
    r = rolling_var(m, 3; partial = true)
    @test isequal(r[1:4], [NaN, missing, missing, missing]) &&
        relerr(r[5], bvar([3.0, 5.0, 8.0])) < 1e-12 &&
        relerr(r[6], bvar([5.0, 8.0, 9.0])) < 1e-12
    z = [1.0, 2.0, Inf, 3.0, 4.0, 5.0, NaN, 1.0, 2.0, 3.0, -Inf, 4.0, 6.0, 9.0]
    for k in (2, 3, 4)
        r = rolling_var(z, k)
        for i in k:length(z)
            w = z[i - k + 1:i]
            all(isfinite, w) ? (@test relerr(r[i], bvar(w)) < 1e-12) : (@test isnan(r[i]))
        end
        @test isequal(rolling_std(z, k),
                      map(v -> ismissing(v) ? v : sqrt(v), rolling_var(z, k)))
    end
    @test isequal(rolling_var([Inf, Inf, 1.0, 2.0], 2), [missing, NaN, NaN, 0.5])
    @test isequal(rolling_var([NaN, 1.0, 2.0, 4.0], 2), [missing, NaN, 0.5, 2.0])
    # never negative; equal values give 0
    c = fill(3.3, 12)
    @test all(==(0.0), rolling_var(c, 4; partial = true)[2:end])
    @test all(==(0.0), rolling_std(c, 5; partial = true)[2:end])
    c2 = [fill(0.1, 5); fill(1e9 + 0.3, 5); fill(0.1, 5)]
    @test all(>=(0.0), skipmissing(rolling_var(c2, 3)))
    @test rolling_var(c2, 3)[end] == 0.0
    # offsets, leaving spikes, trends: exact variance
    rng = StableRNG(31)
    @test maxvarerr(1e9 .+ 1e-3 .* randn(rng, 3000), 4) < 1e-10
    @test maxvarerr(1e9 .+ 1e-3 .* randn(rng, 3000), 50) < 1e-10
    @test maxvarerr(1e9 .+ randn(rng, 3000), 7) < 1e-10
    @test maxvarerr(1e9 .+ 1e-3 .* randn(rng, 3000), 6; std = true) < 1e-10
    s8 = randn(rng, 3000); s8[1:100:end] .= 1e8
    @test maxvarerr(s8, 20) < 1e-10
    s16 = randn(rng, 3000); s16[1:100:end] .= 1e16
    @test maxvarerr(s16, 20) < 1e-10
    @test maxvarerr(cumsum(randn(rng, 3000)), 30) < 1e-10
    @test maxvarerr(1e6 .* (1:3000) .+ randn(rng, 3000), 30) < 1e-10
    @test maxvarerr([fill(1e6, 50); randn(rng, 50); fill(7.0, 50)], 9) < 1e-10
    @test maxvarerr(Float64.(rand(rng, 1:10, 3000)), 5) < 1e-10
    @test maxvarerr(randn(rng, 3000), 100; partial = true) < 1e-10
    @test maxvarerr(1e9 .+ 1e-3 .* randn(rng, 300), 10; partial = true) < 1e-10
    # well-conditioned data: Statistics.var, to rounding
    v = randn(rng, 500)
    r = rolling_var(v, 12)
    @test all(i -> relerr(r[i], var(v[i - 11:i])) < 1e-9, 12:500)
    r = rolling_std(v, 12)
    @test all(i -> relerr(r[i], std(v[i - 11:i])) < 1e-9, 12:500)
    # a huge value gives Inf, as var; later windows fine
    h = [1e200, -1e200, 1.0, 2.0, 4.0, 1e308, -1e308, 1.0, 2.0, 3.0]
    r = rolling_var(h, 2)
    @test isequal(r[1:3], [missing, Inf, Inf]) && r[4] == 0.5 && r[5] == 2.0
    @test isinf(r[6]) && isinf(r[7]) && isinf(r[8]) && r[9] == 0.5 && r[10] == 0.5
    # Float32 is computed in Float64 and rounded once
    f32 = Float32.(1e4 .+ randn(rng, 200))
    r = rolling_var(f32, 5; partial = true)
    @test all(i -> relerr(Float64(r[i]), bvar(Float64.(f32[max(i - 4, 1):i]))) < 1e-6,
              2:200)
    # against the variance of each window on random data
    for n in (0, 1, 2, 9, 60), k in (1, 2, 3, 10, 100), partial in (false, true)
        v = randn(rng, n)
        r = rolling_var(v, k; partial)
        @test length(r) == n
        for i in 1:n
            if i < k && !partial
                @test ismissing(r[i])
            else
                w = v[max(i - k + 1, 1):i]
                length(w) < 2 ? (@test isnan(r[i])) : (@test relerr(r[i], bvar(w)) < 1e-10)
            end
        end
        mv = um(Float64)[rand(rng) < 0.2 ? missing : randn(rng) for _ in 1:n]
        r = rolling_var(mv, k; partial)
        for i in 1:n
            w = mv[max(i - k + 1, 1):i]
            if (i < k && !partial) || any(ismissing, w)
                @test ismissing(r[i])
            elseif length(w) >= 2
                @test relerr(r[i], bvar(collect(Float64, w))) < 1e-10
            end
        end
    end
end

@testset "rolling: any function" begin
    x = [3.0, 1.0, 4.0, 1.0, 5.0]
    @test isequal(rolling(sum, x, 2), [missing, 4.0, 5.0, 5.0, 6.0])
    @test eltype(rolling(sum, x, 2)) == um(Float64)
    @test rolling(sum, x, 2; partial = true) == [3.0, 4.0, 5.0, 5.0, 6.0]
    @test eltype(rolling(sum, x, 2; partial = true)) == Float64
    @test isequal(rolling(median, x, 3), [missing, missing, 3.0, 1.0, 4.0])
    @test isequal(rolling(w -> w[end] - w[1], x, 3), [missing, missing, 1.0, 0.0, 1.0])
    @test rolling(first, x, 1) == x && eltype(rolling(first, x, 1)) == Float64
    @test rolling(length, x, 3; partial = true) == [1, 2, 3, 3, 3]
    @test isequal(rolling(length, x, 9), fill(missing, 5)) &&
        eltype(rolling(length, x, 9)) == Missing
    @test rolling(sum, Float64[], 2) == Missing[] &&
        eltype(rolling(sum, Float64[], 2)) == Missing
    @test isequal(rolling(sum, [2.0], 2), [missing]) &&
        rolling(sum, [2.0], 2; partial = true) == [2.0]
    # f runs on every window, as on the plain loop, for any k
    rng = StableRNG(41)
    for n in (0, 1, 2, 9, 40), k in (1, 2, 3, 10, 100), partial in (false, true)
        v = randn(rng, n)
        @test isequal(rolling(w -> quantile(w, 0.25), v, k; partial),
            n == 0 ? Missing[] : wref(w -> quantile(w, 0.25), v, k; partial))
    end
    # f sees missing and decides
    m = [1.0, missing, 3.0, 4.0]
    @test isequal(rolling(sum, m, 2), [missing, missing, missing, 7.0])
    @test isequal(rolling(w -> sum(skipmissing(w)), m, 2), [missing, 1.0, 3.0, 7.0])
    @test eltype(rolling(w -> sum(skipmissing(w)), m, 2)) == um(Float64)
    @test rolling(w -> count(ismissing, w), m, 2; partial = true) == [0, 1, 1, 0]
    @test isequal(rolling(w -> any(ismissing, w) ? missing : 1, m, 1), [1, missing, 1, 1])
    @test unique(rolling(w -> eltype(w), m, 2; partial = true)) == [um(Float64)]
    # f may change its copy; input and later windows safe
    y = [5, 3, 8, 1, 9]
    keep = copy(y)
    r = rolling(w -> (sort!(w); w[1]), y, 3; partial = true)
    @test_throws ArgumentError rolling(sort!, y, 3)
    @test r == [5, 3, 3, 1, 1] && y == keep
    r = rolling(w -> (w .= 0; 7), y, 2)
    @test isequal(r, [missing, 7, 7, 7, 7]) && y == keep
    seen = Vector{Int}[]
    rolling(w -> (push!(seen, copy(w)); 0), y, 2)
    @test seen == [[5, 3], [3, 8], [8, 1], [1, 9]]
    # the window is a Vector, also for a view or a range
    @test isequal(rolling(w -> w isa Vector{Int}, view(y, 1:4), 2),
                  [missing, true, true, true])
    @test rolling(sum, 1:4, 2; partial = true) == [1, 3, 5, 7]
    # results combine as in mutate
    @test eltype(rolling(w -> length(w) == 1 ? 1 : 2.5, [1, 2, 3], 2; partial = true)) ==
        Float64
    @test eltype(rolling(w -> w[end] > 2 ? missing : 1, [1, 2, 3], 1)) == um(Int)
    @test isequal(rolling(w -> w[end] > 2 ? missing : 1, [1, 2, 3], 1), [1, 1, missing])
    @test rolling(w -> "n$(length(w))", [1, 2, 3], 2; partial = true) == ["n1", "n2", "n2"]
    @test eltype(rolling(w -> w[end] == 1 ? 1 : 2, [1, 2], 1)) == Int
    @test msg(() -> rolling(w -> w[end] == 1 ? 1 : "a", [1, 2], 1)) ==
        "rolling: a column mixes element types. Got result holds Int64 and String. " *
        "Give the column one element type, for example by converting the values."
    @test msg(() -> rolling(w -> w[end] == 1 ? 1 : 2.5, [1, 2], 1;
                            partial = true)) === nothing
    # f must give one value
    @test msg(() -> rolling(w -> w, [1, 2, 3], 2)) ==
        "rolling: f must give a single value per window. Got f gave a vector of 2 values " *
        "for the window ending at row 2. Reduce the window to one value, for example " *
        "with sum or last."
    @test msg(() -> rolling(w -> w[1:1], [1, 2, 3], 2)) ==
        "rolling: f must give a single value per window. Got f gave a vector of 1 value " *
        "for the window ending at row 2. Reduce the window to one value, for example " *
        "with sum or last."
    @test msg(() -> rolling(w -> (1, 2), [1, 2, 3], 2)) ==
        "rolling: f must give a single value per window. Got f gave a value of type " *
        "Tuple{Int64, Int64} for the window ending at row 2. Reduce the window to one " *
        "value, for example with sum or last."
    @test msg(() -> rolling(w -> (a = 1,), [1, 2], 1)) isa String
    @test msg(() -> rolling(w -> Table(; a = [1]), [1, 2], 1)) ==
        "rolling: f must give a single value per window. Got f gave a table for the " *
        "window ending at row 1. Reduce the window to one value, for example with sum " *
        "or last."
    @test msg(() -> rolling(w -> nothing, [1, 2, 3], 2)) ==
        "rolling: f returned nothing. Got the window ending at row 2. Return a value; " *
        "use missing for an absent one."
    @test msg(() -> rolling(w -> 1, [1, 2, 3], 4)) === nothing
    @test msg(() -> rolling(sort!, [1, 2], 2)) ==
        "rolling: sort! changes its argument, the input table would change. Got sort!. " *
        "Write sort or a function that returns a new vector."
    @test msg(() -> rolling(5, [1, 2], 2)) ==
        "rolling: f must be a function. Got 5. Write rolling(mean, x, 3), with mean " *
        "from Statistics."
    @test msg(() -> rolling(sum, [1, 2], 0)) ==
        "rolling: k must be at least 1. Got 0. A window holds the k rows that end at the " *
        "current row; k = 1 is the row alone."
    @test msg(() -> rolling(sum, [1, 2], 1.5)) ==
        "rolling: k must be an integer. Got 1.5. Write rolling(f, x, 3) for a window of " *
        "three rows."
    @test msg(() -> rolling(sum, 5, 2)) ==
        "rolling: x must be a vector. Got 5. Pass a column, for example " *
        "rolling(f, t.x, 3)."
    @test msg(() -> rolling(sum, [1, 2], 2; partial = 1)) ==
        "rolling: partial must be true or false. Got 1. Write partial = true to also " *
        "get the first k - 1 rows from shorter windows."
    # an error inside f is the user's own
    @test_throws DomainError rolling(w -> sqrt(w[end]), [1.0, -1.0], 1)
    # any element type
    @test rolling(w -> join(w, "+"), ["a", "b", "c"], 2; partial = true) ==
        ["a", "a+b", "b+c"]
    @test isequal(rolling(w -> maximum(w), Any[1, 2.5, 3], 2), [missing, 2.5, 3])
end

@testset "rolling: function, pipe and macro forms, groups, panels" begin
    t = Table(; g = ["a", "a", "a", "b", "b", "c"], x = [1.0, 2.0, 4.0, 8.0, 16.0, 32.0])
    m2 = Base.Fix2(rolling_mean, 2)
    want = [missing, 1.5, 3.0, missing, 12.0, missing]
    # the specification forms
    r = check_forms_agree(mutate, t; m = :x => m2)
    @test isequal(r.m, [missing, 1.5, 3.0, 6.0, 12.0, 24.0]) && eltype(r.m) == um(Float64)
    r = check_input_unchanged(t -> mutate(t; m = :x => m2), t)
    check_concrete_eltypes(r)
    @test isequal(mutate(t; s = :x => Base.Fix2(rolling_sum, 2)).s,
        [missing, 3.0, 6.0, 12.0, 24.0, 48.0])
    @test isequal(mutate(t, across(:x, (m = m2, v = Base.Fix2(rolling_var, 2)))).x_m,
        [missing, 1.5, 3.0, 6.0, 12.0, 24.0])
    @test isequal(mutate(t; m = :x => (x -> rolling_max(x, 2))).m,
                  [missing, 2.0, 4.0, 8.0, 16.0, 32.0])
    @test isequal(mutate(t; m = [:x, :g] => (x, g) -> rolling_min(x, 2)).m,
        [missing, 1.0, 2.0, 4.0, 8.0, 16.0])
    @test isequal(where(t, :x => (x -> coalesce.(rolling_sum(x, 2) .> 5, false))).x,
                  [4.0, 8.0, 16.0, 32.0])
    # the macro forms
    k = 2
    e = @check_macro(mutate(t; m = :x => m2), @mutate(t, m = rolling_mean(x, 2)))
    @test isequal(e.m, [missing, 1.5, 3.0, 6.0, 12.0, 24.0])
    @check_macro(mutate(t; m = :x => m2), @mutate(t, m = rolling_mean(x, $k)))
    @check_macro(mutate(t; m = :x => (x -> rolling_mean(x, 2; partial = true))),
        @mutate(t, m = rolling_mean(x, 2; partial = true)))
    @check_macro(mutate(t; m = :x => (x -> rolling(mean, x, 2))),
                 @mutate(t, m = rolling(mean, x, 2)))
    @test isequal(@mutate(t, d = x - rolling_mean(x, 2)).d,
                  [missing, 0.5, 1.0, 2.0, 4.0, 8.0])
    @test @mutate(t, d = rolling_sum(x, 2) / rolling_sum(x, 2)).d[2:6] == ones(5)
    @test @mutate(t, m = rolling_max(x, 2; partial = true)).m ==
        [1.0, 2.0, 4.0, 8.0, 16.0, 32.0]
    @test isequal(@mutate(t, m = rolling(w -> w[1], x, 2)).m,
                  [missing, 1.0, 2.0, 4.0, 8.0, 16.0])
    f = median
    @test isequal(@mutate(t, m = rolling($f, x, 3)).m,
                  [missing, missing, 2.0, 4.0, 8.0, 16.0])
    @test isequal(@mutate(t, m = rolling(f, x, 3)).m,
                  [missing, missing, 2.0, 4.0, 8.0, 16.0])
    @test @where(t, rolling_sum(x, 2) > 5).x == [4.0, 8.0, 16.0, 32.0]
    v = @mutate(t, var"my col" = rolling_std(x, 2))
    @test names(v)[end] == Symbol("my col")
    # a window starts again in each group
    gt = group_by(t, :g)
    r = mutate(gt; m = :x => m2)
    @test isequal(r.m, want) && r isa GroupedTable
    @test isequal(@mutate(gt, m = rolling_mean(x, 2)).m, want)
    @test isequal(mutate(gt; m = :x => Base.Fix2(rolling_sum, 5)).m, fill(missing, 6))
    @test eltype(mutate(gt; m = :x => Base.Fix2(rolling_sum, 5)).m) == um(Float64)
    @test mutate(gt; m = :x => (x -> rolling_sum(x, 5; partial = true))).m ==
        [1.0, 3.0, 7.0, 8.0, 24.0, 32.0]
    @test isequal(mutate(gt; m = :x => (x -> rolling(sum, x, 2))).m,
        [missing, 3.0, 6.0, missing, 24.0, missing])
    @test isequal(mutate(gt; v = :x => Base.Fix2(rolling_var, 2)).v,
        [missing, 0.5, 2.0, missing, 32.0, missing])
    @test isequal(mutate(gt; v = :x => Base.Fix2(rolling_min, 2)).v,
        [missing, 1.0, 2.0, missing, 8.0, missing])
    r = check_grouped_input_unchanged(gt -> mutate(gt; m = :x => m2), gt)
    check_concrete_eltypes(getfield(r, :parent))
    # the result of a one-row group
    g1 = group_by(Table(; g = [1, 2, 2], x = [5, 6, 7]), :g)
    @test isequal(mutate(g1; s = :x => Base.Fix2(rolling_sum, 2)).s, [missing, missing, 13])
    # summarize: the last window of each group
    @test isequal(summarize(gt; m = :x => (x -> last(rolling_mean(x, 2)))).m,
                  [3.0, 12.0, missing])
    # a panel runs per series, in time order
    p = PanelTable((store = ["B", "A", "A", "B", "A"], date = [2, 2, 1, 1, 3],
        x = [10.0, 2.0, 1.0, 5.0, 3.0]); id = :store, time = :date)
    r = mutate(p; m = :x => m2)
    @test isequal(r.m, [missing, 1.5, 2.5, missing, 7.5])
    @test r isa PanelTable
    r = @mutate(p, m = rolling_sum(x, 2; partial = true))
    @test r.m == [1.0, 3.0, 5.0, 5.0, 15.0]
    check_panel_unchanged(p -> mutate(p; m = :x => m2), p)
    @test isequal(@mutate(p, m = rolling(sum, x, 3)).m,
                  [missing, missing, 6.0, missing, missing])
    @test isequal(mutate(p; m = :x => Base.Fix2(rolling_min, 2)).m,
                  [missing, 1.0, 2.0, missing, 5.0])
    # a panel grouped by its id as well is a series per group
    r = mutate(group_by(p, :store); m = :x => m2)
    @test isequal(r.m, [missing, 1.5, 2.5, missing, 7.5])
    # no rows, no columns
    e0 = Table(; x = Float64[])
    @test mutate(e0; m = :x => m2).m == um(Float64)[] &&
        eltype(mutate(e0; m = :x => m2).m) == um(Float64)
    @test eltype(mutate(group_by(Table(; g = Int[], x = Float64[]), :g); m = :x => m2).m) ==
        um(Float64)
    # inner functions are type-stable
    xi, xf, xm = [1, 2, 3, 4], [1.0, 2.0, 3.0, 4.0], um(Float64)[1.0, missing, 3.0, 4.0]
    @test (@inferred TableOps._slide(TableOps._SumI(0), xi, 2, false, TableOps._ESum{Int}(),
        um(Int))) isa Vector{um(Int)}
    @test (@inferred TableOps._slide(TableOps._SumF(2), xf, 2, true,
        TableOps._EMean{Float64}(), Float64)) isa Vector{Float64}
    @test (@inferred TableOps._slide(TableOps._SumF(2), xm, 2, true,
        TableOps._ESum{Float64}(), um(Float64))) isa Vector{um(Float64)}
    @test (@inferred TableOps._slide(TableOps._VarS(), xf, 2, false,
        TableOps._EVar{Float64,true}(), um(Float64))) isa Vector{um(Float64)}
    @test (@inferred TableOps._slide(TableOps._Queue{Float64,:max}(2), xm, 2, false,
        TableOps._EExt(), um(Float64))) isa Vector{um(Float64)}
    @test (@inferred TableOps._slide(TableOps._Queue{String,:min}(2), ["a", "b"], 2, true,
        TableOps._EExt(), String)) isa Vector{String}
    # window_function: all of them, composed or fixed
    for f in (rolling_sum, rolling_mean, rolling_min, rolling_max, rolling_var, rolling_std,
              rolling)
        @test window_function(f) === true
        @test window_function(Base.Fix2(f, 3)) === true
        @test window_function(f ∘ identity) === true
        @test window_function(identity ∘ f) === true
    end
    @test window_function(Base.Fix1(rolling, mean)) === true
    @test window_function(mean) === false && window_function(sum) === false
end

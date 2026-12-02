using Test, TableOps, StableRNGs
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

@testset "lag and lead" begin
    x = [10, 20, 30, 40]
    @test isequal(lag(x), [missing, 10, 20, 30]) && eltype(lag(x)) == um(Int)
    @test isequal(lead(x), [20, 30, 40, missing]) && eltype(lead(x)) == um(Int)
    @test lag(x; default = 0) == [0, 10, 20, 30] && eltype(lag(x; default = 0)) == Int
    @test lead(x; default = 0) == [20, 30, 40, 0]
    @test isequal(lag(x, 2), [missing, missing, 10, 20])
    @test isequal(lead(x, 3), [40, missing, missing, missing])
    @test lag(x, 0) == x && lag(x, 0) !== x && eltype(lag(x, 0)) == um(Int)
    @test lead(x, 0; default = 5) == x
    @test isequal(lag(x, 4), fill(missing, 4)) && isequal(lag(x, 99), fill(missing, 4))
    @test lead(x, 99; default = -1) == fill(-1, 4)
    @test lag(x, typemax(Int); default = 0) == zeros(Int, 4)
    @test lag(x, UInt8(1); default = 0) == [0, 10, 20, 30]
    @test lag(x, big(2); default = 0) == [0, 0, 10, 20]
    # types of the result
    r = lag([1.5, 2.5]; default = 0)
    @test r == [0.0, 1.5] && eltype(r) == Float64
    r = lag([1, 2]; default = 0.5)
    @test r == [0.5, 1.0] && eltype(r) == Float64
    @test eltype(lag(Int8[1, 2]; default = 0)) == Int
    @test eltype(lag(Int8[1, 2]; default = Int8(0))) == Int8
    @test eltype(lag(Float32[1, 2]; default = 0)) == Float64
    @test eltype(lag(["a", "b"])) == um(String)
    r = lag(["a", "b"]; default = "z")
    @test r == ["z", "a"] && eltype(r) == String
    @test isequal(lag([1, missing, 3]), [missing, 1, missing])
    @test eltype(lag([1, missing, 3]; default = 0)) == um(Int)
    @test isequal(lag([1, missing, 3]; default = 0), [0, 1, missing])
    @test eltype(lag(um(Int)[1, 2]; default = missing)) == um(Int)
    @test isequal(lag([1, 2]; default = missing), [missing, 1])
    @test isequal(lag([NaN, 1.0]), [missing, NaN])
    @test eltype(lag([missing, missing])) == Missing
    for f in (lag, lead)
        r = f([missing, missing]; default = 0)
        @test isequal(r, f === lag ? [0, missing] : [missing, 0])
        @test eltype(r) == um(Int)
        @test eltype(f([missing, missing]; default = "a")) == um(String)
        @test eltype(f([missing]; default = missing)) == Missing
        @test eltype(f([missing, missing]; default = 1.5)) == um(Float64)
    end
    @test lag(Int[]) == um(Int)[] && eltype(lag(Int[])) == um(Int)
    @test lead(String[]; default = "a") == String[]
    @test isequal(lag([5]), [missing]) && lag([5]; default = 0) == [0]
    @test isequal(lag(view([1, 2, 3, 4], 2:4)), [missing, 2, 3])
    @test lag(1:3; default = 0) == [0, 1, 2] && eltype(lag(1:3; default = 0)) == Int
    v = [1, 2]
    r = lag(v, 0; default = 0)
    @test r == v && r !== v && v == [1, 2]
    @test_throws ArgumentError lag([1, 2], -1)
    @test msg(() -> lag(x, -1)) ==
        "lag: k must not be negative. Got -1. A negative k would look the other way; " *
        "write lead(x, 1)."
    @test msg(() -> lead(x, -2)) ==
        "lead: k must not be negative. Got -2. A negative k would look the other way; " *
        "write lag(x, 2)."
    for k in (1.5, "a", true, missing, nothing, 1.0)
        @test msg(() -> lag(x, k)) ==
            "lag: k must be an integer. Got $(repr(k)). " *
            "Write lag(x, 1) to shift by one row."
    end
    @test msg(() -> lag(5)) ==
        "lag: x must be a vector. Got 5. Pass a column, for example :x => lag or lag(t.x)."
    @test msg(() -> lead((a = 1,))) ==
        "lead: x must be a vector. Got (a = 1,). " *
        "Pass a column, for example :x => lead or lead(t.x)."
    @test msg(() -> lag(x; default = [1, 2])) ==
        "lag: default must be a single value. Got [1, 2]. " *
        "Write default = 0, or leave it out to use missing."
    @test msg(() -> lag(x; default = nothing)) ==
        "lag: default must be a single value. Got nothing. " *
        "Write default = 0, or leave it out to use missing."
    @test msg(() -> lag(x; default = (1, 2))) ==
        "lag: default must be a single value. Got (1, 2). " *
        "Write default = 0, or leave it out to use missing."
    @test occursin("lag: default must be a single value. Got 1×1 Table.",
                   msg(() -> lag(x; default = Table(; a = [1]))))
    @test msg(() -> lag(x; default = "a")) ==
        "lag: the values do not combine. " *
        "Got the column and the default: Int64 and String. " *
        "Numbers combine with numbers; any other mix is an error. " *
        "Convert the values to one type first."
    @test msg(() -> lag(["a"]; default = 0)) ==
        "lag: the values do not combine. " *
        "Got the column and the default: String and Int64. " *
        "Numbers combine with numbers; any other mix is an error. " *
        "Convert the values to one type first."
    @test occursin("lead: the values do not combine. " *
                   "Got the column and the default: Bool and Int64.",
                   msg(() -> lead([true]; default = 1)))
    @test msg(() -> lag([2^53 + 1]; default = 0.5)) ==
        "lag: an integer has no exact Float64 value. Got x holds 9007199254740993. " *
        "Convert the values yourself, or return only integers or only floats. " *
        "Float64 holds every integer up to 2^53."
    @test msg(() -> lag([1.5]; default = 2^53 + 1)) ==
        "lag: an integer has no exact Float64 value. Got default holds 9007199254740993. " *
        "Convert the values yourself, or return only integers or only floats. " *
        "Float64 holds every integer up to 2^53."
    # types are known from the argument types
    @test @inferred(lag(x)) isa Vector{um(Int)}
    @test @inferred(lag(x, 2; default = 0)) isa Vector{Int}
    @test @inferred(lead(um(Float64)[1.0], 1; default = 0.0)) isa Vector{um(Float64)}
    @test @inferred(lag(["a"]; default = "b")) isa Vector{String}
    @test @inferred(TableOps._shiftfill(um(Int), x, 1, missing, true)) isa Vector{um(Int)}
    # reference: a loop
    rng = StableRNG(1)
    for n in (0, 1, 2, 7, 50), k in (0, 1, 3, 100)
        v = rand(rng, 1:9, n)
        ref(back) = [(j = back ? i - k : i + k; 1 <= j <= n ? v[j] : -1) for i in 1:n]
        @test lag(v, k; default = -1) == ref(true)
        @test lead(v, k; default = -1) == ref(false)
    end
end

@testset "ranks" begin
    x = [10.0, 20.0, 20.0, missing, 30.0, NaN, 10.0]
    @test isequal(row_number(x), [1, 3, 4, missing, 5, 6, 2])
    @test isequal(min_rank(x), [1, 3, 3, missing, 5, 6, 1])
    @test isequal(dense_rank(x), [1, 2, 2, missing, 3, 4, 1])
    @test isequal(percent_rank(x), [0.0, 2 / 5, 2 / 5, missing, 4 / 5, 1.0, 0.0])
    @test isequal(cume_dist(x), [2 / 6, 4 / 6, 4 / 6, missing, 5 / 6, 1.0, 2 / 6])
    @test isequal(ntile(x, 3), [1, 2, 2, missing, 3, 3, 1])
    for f in (row_number, min_rank, dense_rank, x -> ntile(x, 2))
        @test eltype(f(x)) == um(Int)
    end
    @test eltype(percent_rank(x)) == um(Float64) && eltype(cume_dist(x)) == um(Float64)
    # no missing: plain element types
    y = [3, 1, 2, 1]
    @test row_number(y) == [4, 1, 3, 2] && eltype(row_number(y)) == Int
    @test min_rank(y) == [4, 1, 3, 1] && eltype(min_rank(y)) == Int
    @test dense_rank(y) == [3, 1, 2, 1]
    @test percent_rank(y) == [1.0, 0.0, 2 / 3, 0.0] && eltype(percent_rank(y)) == Float64
    @test cume_dist(y) == [1.0, 0.5, 0.75, 0.5] && eltype(cume_dist(y)) == Float64
    @test ntile(y, 2) == [2, 1, 2, 1] && eltype(ntile(y, 2)) == Int
    # one value, no values, only missing
    @test percent_rank([5]) == [0.0] && cume_dist([5]) == [1.0] && min_rank([5]) == [1]
    @test ntile([5], 3) == [1] && row_number([5]) == [1] && dense_rank([5]) == [1]
    @test isequal(percent_rank([missing, 1]), [missing, 0.0])
    @test isequal(cume_dist([missing, 1, 2]), [missing, 0.5, 1.0])
    for f in (row_number, min_rank, dense_rank, percent_rank, cume_dist, x -> ntile(x, 2))
        @test f(Int[]) == [] && f(Float64[]) isa Vector
        r = f([missing, missing])
        T = f === percent_rank || f === cume_dist ? Float64 : Int
        @test all(ismissing, r) && length(r) == 2 && eltype(r) == um(T)
        @test isequal(f(um(Int)[]), [])
    end
    @test eltype(row_number(Int[])) == Int && eltype(percent_rank(Int[])) == Float64
    @test eltype(row_number([missing, missing])) == um(Int)
    # order: strings, Inf, -0.0, NaN
    @test min_rank(["b", "a", "b"]) == [2, 1, 2] && row_number(["b", "a", "b"]) == [2, 1, 3]
    @test min_rank([Inf, -Inf, 0.0, Inf]) == [3, 1, 2, 3]
    @test min_rank([-0.0, 0.0, 1.0]) == [1, 1, 3] && row_number([0.0, -0.0]) == [1, 2]
    @test min_rank([NaN, 1.0, NaN, Inf]) == [3, 1, 3, 2]
    @test dense_rank([NaN, NaN]) == [1, 1]
    @test min_rank(view([5, 4, 3, 2], 2:4)) == [3, 2, 1]
    for (f, name) in ((row_number, :row_number), (min_rank, :min_rank),
                      (dense_rank, :dense_rank), (percent_rank, :percent_rank),
                      (cume_dist, :cume_dist), (x -> ntile(x, 2), :ntile))
        @test msg(() -> f(ZeroBased(3))) ==
            "$name: x must be indexed from 1. Got axes (0:2,). " *
            "Pass collect(x) to get a vector indexed from 1."
    end
    @test row_number(view([5, 4, 3, 2], 2:4)) == [3, 2, 1]
    @test min_rank(1:3) == [1, 2, 3] && min_rank(Bool[true, false]) == [2, 1]
    # ntile
    @test ntile(1:7, 4) == [1, 1, 2, 2, 3, 3, 4]
    @test ntile(1:10, 3) == [1, 1, 1, 1, 2, 2, 2, 3, 3, 3]
    @test ntile(1:5, 2) == [1, 1, 1, 2, 2]
    @test ntile(1:2, 5) == [1, 2] && ntile(1:4, 4) == [1, 2, 3, 4]
    @test ntile(1:4, 1) == [1, 1, 1, 1] && ntile(1:4, big(2)) == [1, 1, 2, 2]
    @test ntile([1, 1, 1, 2, 2, 3], 3) == [1, 1, 2, 2, 3, 3]
    @test isequal(ntile([3, missing, 1, 2, missing], 2), [2, missing, 1, 1, missing])
    @test ntile(1:3, typemax(Int)) == [1, 2, 3]
    # larger groups first, as SQLite (2026-12-02)
    @test ntile(1:7, 5) == [1, 1, 2, 2, 3, 4, 5]
    @test ntile(1:10, 4) == [1, 1, 1, 2, 2, 2, 3, 3, 4, 4]
    @test ntile(1:9, 6) == [1, 1, 2, 2, 3, 3, 4, 5, 6]
    # values of SQLite window functions, 2026-12-01
    s = [10, 20, 20, 30, 10]
    @test min_rank(s) == [1, 3, 3, 5, 1] && dense_rank(s) == [1, 2, 2, 3, 1]
    @test percent_rank(s) == [0.0, 0.5, 0.5, 1.0, 0.0]
    @test cume_dist(s) == [0.4, 0.8, 0.8, 1.0, 0.4]
    @test ntile(s, 3) == [1, 2, 2, 3, 1]
    # errors
    for (f, name) in ((row_number, :row_number), (min_rank, :min_rank),
                      (dense_rank, :dense_rank), (percent_rank, :percent_rank),
                      (cume_dist, :cume_dist), (x -> ntile(x, 2), :ntile))
        @test msg(() -> f(5)) ==
            "$name: x must be a vector. Got 5. " *
            "Pass a column, for example :x => $name or $name(t.x)."
        @test msg(() -> f([1 + 2im])) ==
            "$name: the values have no order. Got element type Complex{Int64}. " *
            "Ranks need values that isless can compare, such as numbers or strings; " *
            "convert the column first."
        @test msg(() -> f(Any[1, "a"])) ==
            "$name: the values have no order. Got element type Any. " *
            "Ranks need values that isless can compare, such as numbers or strings; " *
            "convert the column first."
    end
    @test msg(() -> row_number()) ==
        "row_number: needs a vector. Got no argument. Write row_number(x) for the " *
        "places of the values of x, or row_number(1:n()) in a macro to number the rows."
    for k in (0, -1, 1.5, true, "a", missing, nothing)
        @test msg(() -> ntile(1:4, k)) ==
            "ntile: k must be a positive integer. Got $(repr(k)). " *
            "Write ntile(x, 4) for quartiles."
    end
    @test msg(() -> ntile(5, 2)) ==
        "ntile: x must be a vector. Got 5. " *
        "Pass a column, for example :x => ntile or ntile(t.x)."
    @test @inferred(row_number(y)) isa Vector{Int}
    @test @inferred(min_rank(x)) isa Vector{um(Int)}
    @test @inferred(percent_rank(y)) isa Vector{Float64}
    @test @inferred(cume_dist(x)) isa Vector{um(Float64)}
    @test @inferred(ntile(y, 2)) isa Vector{Int}
    @test @inferred(dense_rank(["a", "b"])) isa Vector{Int}
    # reference: fill the group sizes in place order
    function ntile_ref(rn, m, k)
        kk = min(k, max(m, 1))
        q, rem = divrem(m, kk)
        g = Int[]
        for j in 1:kk, _ in 1:(j <= rem ? q + 1 : q)
            push!(g, j)
        end
        [ismissing(r) ? missing : g[r] for r in rn]
    end
    rng = StableRNG(2)
    for n in (1, 5, 40, 200)
        v = [rand(rng) < 0.2 ? missing : rand(rng, 1:12) for _ in 1:n]
        pres = [(i, a) for (i, a) in enumerate(v) if !ismissing(a)]
        m = length(pres)
        rn = [ismissing(a) ? missing :
              count(p -> p[2] < a, pres) + count(p -> p[2] == a && p[1] < i, pres) + 1
              for (i, a) in enumerate(v)]
        mr = [ismissing(a) ? missing : count(p -> p[2] < a, pres) + 1 for a in v]
        dr = [ismissing(a) ? missing : length(unique(p[2] for p in pres if p[2] < a)) + 1
              for a in v]
        pr = [ismissing(a) ? missing : m == 1 ? 0.0 : (count(p -> p[2] < a, pres)) / (m - 1)
              for a in v]
        cd = [ismissing(a) ? missing : count(p -> p[2] <= a, pres) / m for a in v]
        @test isequal(row_number(v), rn) && isequal(min_rank(v), mr)
        @test isequal(dense_rank(v), dr) && isequal(percent_rank(v), pr)
        @test isequal(cume_dist(v), cd)
        for k in (1, 3, 7)
            @test isequal(ntile(v, k), ntile_ref(rn, m, k))
        end
    end
    for m in 1:12, k in 1:12
        v = [rand(rng) < 0.3 ? missing : rand(rng, 1:5) for _ in 1:m]
        rn = row_number(v)
        @test isequal(ntile(v, k), ntile_ref(rn, count(!ismissing, v), k))
        @test ntile(1:m, k) == ntile_ref(collect(1:m), m, k)
    end
end

@testset "between" begin
    x = [1, 5, 10, missing]
    @test isequal(between(x, 2, 10), [false, true, true, missing])
    @test eltype(between(x, 2, 10)) == um(Bool)
    r = between([1, 5, 10], 2, 10)
    @test r == [false, true, true] && r isa Vector{Bool}
    @test between([1, 5, 10], 10, 2) == [false, false, false]
    @test between([1, 5, 10], 5, 5) == [false, true, false]
    @test isequal(between([1, 5, 10], missing, 8), [missing, missing, false])
    @test isequal(between([1, 5, 10], 2, missing), [false, missing, missing])
    @test eltype(between([1, 5, 10], 2, missing)) == um(Bool)
    @test isequal(between([missing, 5], 10, 2), [missing, false])
    @test between([1, 5, 10], [0, 6, 0], [2, 7, 9]) == [true, false, false]
    @test isequal(between([1, 5], [0, missing], 9), [true, missing])
    @test between([NaN, 5.0], 1, 10) == [false, true]
    @test between([0.5, 2.0], 1, Inf) == [false, true]
    @test between(["b", "z"], "a", "c") == [true, false]
    @test between(1:3, 1.5, 2.5) == [false, true, false]
    @test between(Int[], 1, 2) == Bool[] && between(Int[], 1, 2) isa Vector{Bool}
    @test between(view([1, 5, 10], 2:3), 5, 5) == [true, false]
    @test @inferred(between([1, 2], 1, 2)) isa Vector{Bool}
    @test @inferred(between(x, 1, 2)) isa Vector{um(Bool)}
    @test msg(() -> between(5, 1, 10)) ==
        "between: x must be a vector. Got 5. Pass a column, for example between(t.x, 1, 5)."
    @test msg(() -> between([1, 2, 3], [1, 2], 3)) ==
        "between: lo has the wrong length. Got lo has 2 values, x has 3. " *
        "Give one value, or one value per row."
    @test msg(() -> between([1, 2, 3], 1, [1])) ==
        "between: hi has the wrong length. Got hi has 1 values, x has 3. " *
        "Give one value, or one value per row."
    @test msg(() -> between([1, 2], "a", 3)) ==
        "between: x and lo cannot be compared. Got Int64 and String. " *
        "Compare numbers with numbers, or text with text."
    @test msg(() -> between(["a"], 1, "c")) ==
        "between: x and lo cannot be compared. Got String and Int64. " *
        "Compare numbers with numbers, or text with text."
    @test msg(() -> between([1, 2], 1, (1, 2))) ==
        "between: hi must be a value or a vector. Got (1, 2). Write between(x, 1, 5)."
    @test msg(() -> between([1 + 1im], 1, 2)) ==
        "between: x and lo cannot be compared. Got Complex{Int64} and Int64. " *
        "Compare numbers with numbers, or text with text."
end

@testset "case_when" begin
    x = [1, 5, 10, missing]
    r = case_when(x .< 3 => "low", x .< 8 => "mid"; default = "high")
    @test r == ["low", "mid", "high", "high"] && r isa Vector{String}
    r = case_when(x .< 3 => "low", x .< 8 => "mid")
    @test isequal(r, ["low", "mid", missing, missing]) && eltype(r) == um(String)
    @test isequal(case_when(x .< 8 => "a", x .< 3 => "b"), ["a", "a", missing, missing])
    r = case_when(x .< 3 => x .* 10, x .< 8 => x .* 100)
    @test isequal(r, [10, 500, missing, missing]) && eltype(r) == um(Int)
    r = case_when(x .< 3 => 1, x .< 8 => 2.5)
    @test isequal(r, [1.0, 2.5, missing, missing]) && eltype(r) == um(Float64)
    r = case_when(x .< 3 => 1, x .< 8 => 2.5; default = 0)
    @test r == [1.0, 2.5, 0.0, 0.0] && eltype(r) == Float64
    r = case_when(x .< 3 => Int8(1), x .< 8 => 2; default = Int16(0))
    @test r == [1, 2, 0, 0] && eltype(r) == Int
    r = case_when(x .< 3 => 1; default = x)
    @test isequal(r, [1, 5, 10, missing]) && eltype(r) == um(Int)
    r = case_when(x .< 3 => missing, x .< 8 => 2)
    @test isequal(r, [missing, 2, missing, missing]) && eltype(r) == um(Int)
    r = case_when(x .< 3 => missing)
    @test all(ismissing, r) && eltype(r) == Missing && length(r) == 4
    r = case_when(x .< 3 => missing; default = missing)
    @test eltype(r) == Missing
    @test case_when([true, false] => 1; default = 2) == [1, 2]
    @test case_when(Bool[] => 1) == um(Int)[] && eltype(case_when(Bool[] => 1)) == um(Int)
    @test case_when([true] => "a") == ["a"]
    @test eltype(case_when([true] => 1)) == um(Int)
    @test eltype(case_when([true] => "a")) == um(String)
    # abstract eltypes are read for the types they hold
    r = case_when([true, false] => Any[1, 2.5])
    @test isequal(r, [1.0, missing]) && eltype(r) == um(Float64)
    r = case_when([true, false] => Real[1, 2.5]; default = 0)
    @test r == [1.0, 0.0] && eltype(r) == Float64
    r = case_when([true, true] => Any[1, missing])
    @test isequal(r, [1, missing]) && eltype(r) == um(Int)
    r = case_when([true, false] => Any[1, 2]; default = Any[3, 4])
    @test r == [1, 4] && eltype(r) == Int
    r = case_when([true, false] => Any["a", "b"]; default = "c")
    @test r == ["a", "c"] && eltype(r) == String
    r = case_when(Bool[] => Any[]; default = 1)
    @test r == Int[] && eltype(r) == Int
    r = case_when(Bool[] => Any[])
    @test r == [] && eltype(r) == Missing
    @test msg(() -> case_when([true, false] => Any[1, "a"])) ==
        "case_when: the values do not combine. Got Int64 and String. " *
        "Numbers combine with numbers; any other mix is an error. " *
        "Give every value one type."
    @test case_when(BitVector([true, false]) => :a; default = :b) == [:a, :b]
    @test case_when([true, missing] => 1; default = 0) == [1, 0]
    @test case_when([true, false, false] => [1, 2, 3], [false, true, false] => [4, 5, 6];
                    default = [7, 8, 9]) == [1, 5, 9]
    @test case_when(view([true, false], 1:2) => view([1, 2], 1:2); default = 0) == [1, 0]
    @test case_when(x .> 0 => 'a'; default = 'b') == ['a', 'a', 'a', 'b']
    # the values combine like the other combining verbs
    @test msg(() -> case_when([true] => 1, [false] => "a")) ==
        "case_when: the values do not combine. Got Int64 and String. " *
        "Numbers combine with numbers; any other mix is an error. " *
        "Give every value one type."
    @test msg(() -> case_when([true] => 1; default = "a")) ==
        "case_when: the values do not combine. Got Int64 and String. " *
        "Numbers combine with numbers; any other mix is an error. " *
        "Give every value one type."
    @test msg(() -> case_when([true] => 1, [false] => true)) ==
        "case_when: the values do not combine. Got Int64 and Bool. " *
        "Numbers combine with numbers; any other mix is an error. " *
        "Give every value one type."
    @test msg(() -> case_when([true] => 2^53 + 1, [false] => 0.5)) ==
        "case_when: an integer has no exact Float64 value. " *
        "Got value holds 9007199254740993. " *
        "Convert the values yourself, or return only integers or only floats. " *
        "Float64 holds every integer up to 2^53."
    # errors
    @test msg(() -> case_when()) ==
        "case_when: needs at least one condition => value. Got no pairs. " *
        "Write case_when(x .> 1 => \"big\"; default = \"small\")."
    @test msg(() -> case_when(1, 2)) ==
        "case_when: needs condition => value pairs. Got 1, 2. " *
        "Write case_when(x .> 1 => \"big\"; default = \"small\")."
    @test msg(() -> case_when(true => 1)) ==
        "case_when: a condition must be a vector of true, false or missing. " *
        "Got condition 1 is true. Write a comparison on a column, such as x > 1 in a " *
        "macro; for the rest of the rows use default =."
    @test msg(() -> case_when([1, 0] => 1)) ==
        "case_when: a condition must be a vector of true, false or missing. " *
        "Got condition 1 is a vector of Int64. Write a comparison on a column, such as " *
        "x > 1 in a macro; for the rest of the rows use default =."
    @test occursin("case_when: a condition must be a vector of true, false or missing. " *
                   "Got condition 2 is \"a\".",
                   msg(() -> case_when([true] => 1, "a" => 2)))
    @test occursin("case_when: a value must be a single value or a vector. Got 1×1 Table.",
                   msg(() -> case_when([true] => Table(; a = [1]))))
    @test occursin("case_when: a value must be a single value or a vector. Got 1×1 Table.",
                   msg(() -> case_when([true] => 1; default = Table(; a = [1]))))
    @test msg(() -> case_when([true, false] => 1, [true] => 2)) ==
        "case_when: conditions have different lengths. Got condition 2 has 1 values, " *
        "condition 1 has 2. Build every condition from the same columns."
    @test msg(() -> case_when([true, false] => [1, 2, 3])) ==
        "case_when: a value vector has the wrong length. Got value 1 has 3 values, " *
        "the conditions have 2. Give one value, or one value per row."
    @test msg(() -> case_when([true, false] => 1; default = [1])) ==
        "case_when: a value vector has the wrong length. Got default has 1 values, " *
        "the conditions have 2. Give one value, or one value per row."
    @test msg(() -> case_when([true] => nothing)) ==
        "case_when: a value must be a single value or a vector. Got nothing. " *
        "Write condition => 1, condition => x, or condition => missing."
    @test msg(() -> case_when([true] => (1, 2))) ==
        "case_when: a value must be a single value or a vector. Got (1, 2). " *
        "Write condition => 1, condition => x, or condition => missing."
    @test msg(() -> case_when([true] => 1; default = nothing)) ==
        "case_when: a value must be a single value or a vector. Got nothing. " *
        "Write condition => 1, condition => x, or condition => missing."
    # inner loop
    conds, vals = ([true, false, false], [false, true, false]), ([1, 2, 3], 9)
    @test @inferred(TableOps._casefill(Int, conds, vals, 0, 3)) == [1, 9, 0]
    r = @inferred TableOps._casefill(um(Int), conds, vals, missing, 3)
    @test r isa Vector{um(Int)}
end

@testset "window_function" begin
    for f in (lag, lead, row_number, min_rank, dense_rank, percent_rank, cume_dist, ntile)
        @test window_function(f) === true
    end
    for f in (sum, cumsum, x -> x, between, case_when, each(sqrt), identity, n_distinct)
        @test window_function(f) === false
    end
    myrank(x) = x
    @test window_function(myrank) === false
    TableOps.window_function(::typeof(myrank)) = true
    @test window_function(myrank) === true
end

@testset "helpers per group" begin
    t = Table(; g = ["b", "a", "b", "a", "b"], x = [1, 2, 3, 4, 5])
    gt = group_by(t, :g)
    r = mutate(gt; p = :x => lag, q = :x => lead, d = :x => (x -> lag(x, 1; default = 0)))
    @test isequal(r.p, [missing, missing, 1, 2, 3]) && eltype(r.p) == um(Int)
    @test isequal(r.q, [3, 4, 5, missing, missing])
    @test r.d == [0, 0, 1, 2, 3] && eltype(r.d) == Int
    @test r isa GroupedTable
    r = mutate(gt; rn = :x => row_number, mr = :x => min_rank, dr = :x => dense_rank,
               nt = :x => (x -> ntile(x, 2)), pr = :x => percent_rank,
               cd = :x => cume_dist)
    @test r.rn == [1, 1, 2, 2, 3] && r.mr == [1, 1, 2, 2, 3] && r.dr == [1, 1, 2, 2, 3]
    @test r.nt == [1, 1, 1, 2, 2]
    @test r.pr == [0.0, 0.0, 0.5, 1.0, 1.0] && r.cd == [1 / 3, 0.5, 2 / 3, 1.0, 1.0]
    # a spec that reads two columns
    r = mutate(gt; s = [:x, :x] => (a, b) -> case_when(a .> 2 => "big"; default = "small"))
    @test r.s == ["small", "small", "big", "big", "big"]
    r = mutate(gt; k = :x => (x -> case_when(x .== maximum(x) => "last";
                                            default = "other")))
    @test r.k == ["other", "other", "other", "last", "last"]
    # types combine across groups
    r = mutate(gt; v = :x => (x -> lag(x; default = x[1] == 1 ? 0 : 0.5)))
    @test r.v == [0, 0.5, 1, 2, 3] && eltype(r.v) == Float64
    # where keeps the rows that rise
    @test where(gt, :x => (x -> lag(x) .< x)).x == [3, 4, 5]
    @test summarize(gt; top = :x => (x -> lag(x)[end])).top == [2, 3]
    # ungrouped: the whole column is one run
    @test isequal(mutate(t; p = :x => lag).p, [missing, 1, 2, 3, 4])
    # no rows, no groups
    z = group_by(Table(; g = String[], x = Int[]), :g)
    r = mutate(z; p = :x => lag)
    @test nrow(r) == 0 && eltype(r.p) == um(Int)
    # shared checks
    check_forms_agree(mutate, gt, p = :x => lag)
    check_forms_agree(mutate, t, r = :x => min_rank)
    check_grouped_input_unchanged(g -> mutate(g; p = :x => lag), gt)
    check_input_unchanged(t -> mutate(t; p = :x => lag, r = :x => row_number), t)
    check_concrete_eltypes(mutate(gt; p = :x => lag, r = :x => min_rank,
                                  c = :x => cume_dist))
end

@testset "helpers in macros" begin
    t = Table(; g = ["b", "a", "b", "a", "b"], x = [1, 2, 3, 4, 5])
    gt = group_by(t, :g)
    y = @check_macro(mutate(gt; p = :x => lag), @mutate(gt, p = lag(x)))
    @test isequal(y.p, [missing, missing, 1, 2, 3])
    y = @check_macro(mutate(gt; p = :x => (x -> lag(x, 2; default = 0))),
                     @mutate(gt, p = lag(x, 2; default = 0)))
    @test y.p == [0, 0, 0, 0, 1]
    y = @check_macro(mutate(t; r = :x => (x -> case_when(x .> 3 => "a", x .> 1 => "b";
                                                          default = "c"))),
                     @mutate(t, r = case_when(x > 3 => "a", x > 1 => "b"; default = "c")))
    @test y.r == ["c", "b", "b", "a", "a"]
    y = @check_macro(mutate(gt; i = t -> row_number(1:nrow(t))),
                     @mutate(gt, i = row_number(1:n())))
    @test y.i == [1, 1, 2, 2, 3]
    y = @mutate(gt, q = ntile(x, 2), c = cume_dist(x), a = lag(x) - x)
    @test y.q == [1, 1, 1, 2, 2] && isequal(y.a, [missing, missing, -2, -2, -2])
    lo, hi = 2, 4
    @test @mutate(t, b = between(x, $lo, $hi)).b == [false, true, true, true, false]
    @test @where(t, between(x, 2, 4)).x == [2, 3, 4]
    @test @where(t, between(x, 2, 4) && g == "b").x == [3]
    @test @summarize(gt, m = sum(x), r = n()).r == [2, 3]
    @test @mutate(gt, rank = min_rank(-x)).rank == [3, 2, 2, 1, 1]
end

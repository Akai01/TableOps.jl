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
        "Numbers combine with numbers and text with text; any other mix is an error. " *
        "Convert the values to one type first."
    @test msg(() -> lag(["a"]; default = 0)) ==
        "lag: the values do not combine. " *
        "Got the column and the default: String and Int64. " *
        "Numbers combine with numbers and text with text; any other mix is an error. " *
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
        "Numbers combine with numbers and text with text; any other mix is an error. " *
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
        "Numbers combine with numbers and text with text; any other mix is an error. " *
        "Give every value one type."
    @test msg(() -> case_when([true] => 1; default = "a")) ==
        "case_when: the values do not combine. Got Int64 and String. " *
        "Numbers combine with numbers and text with text; any other mix is an error. " *
        "Give every value one type."
    @test msg(() -> case_when([true] => 1, [false] => true)) ==
        "case_when: the values do not combine. Got Int64 and Bool. " *
        "Numbers combine with numbers and text with text; any other mix is an error. " *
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
    for f in (lag, lead)
        @test window_function(f) === true
    end
    # ranks depend on the values, not on row order
    for f in (row_number, min_rank, dense_rank, percent_rank, cume_dist, ntile)
        @test window_function(f) === false
    end
    for f in (sum, cumsum, x -> x, between, case_when, each(sqrt), identity, n_distinct)
        @test window_function(f) === false
    end
    myrank(x) = x
    @test window_function(myrank) === false
    TableOps.window_function(::typeof(myrank)) = true
    @test window_function(myrank) === true
    # a composition or a fixed argument carries the trait of its parts
    @test window_function(lag ∘ identity) === true
    @test window_function(identity ∘ lead) === true
    @test window_function(sum ∘ identity) === false
    @test window_function(Base.Fix2(lag, 1)) === true
    @test window_function(Base.Fix1(lead, [1.0])) === true
    @test window_function(Base.Fix2(sum, 1)) === false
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

ta = Table(; g = ["a", "a", "b"], a = [1.0, 4.0, 9.0], b = [9.0, 16.0, 25.0],
          s = ["x", "y", "z"])
B = [:g, :a, :b, :s]

@testset "across: the specification" begin
    a = across([:a, :b], each(sqrt))
    @test a isa TableOps.Across && a.names == "{col}_{fn}"
    @test sprint(show, a) == "across([:a, :b], each(sqrt); names = \"{col}_{fn}\")"
    @test across(:a, sum; names = "x").names == "x"
    @test across("a", (lo = minimum,)).fns == (lo = minimum,)
    @test across(startswith("a"), [sum, maximum]) isa TableOps.Across
    @test across(everything(), each(abs)) isa TableOps.Across
    @test msg(() -> across(3, sum)) ==
        "across: not a column picker. Got 3. Use a name, a vector of names, a predicate " *
        "such as startswith(\"a\") or contains(r\"^q\"), everything(), of_type(T) " *
        "or except(...)."
    for bad in (5, "sum", Function[], (;), [sum, 3], (a = sum, b = 3), nothing)
        @test msg(() -> across(:a, bad)) ==
            "across: fns is not a function, a vector of functions or a NamedTuple. " *
            "Got $(TableOps._fmt_value(bad)). Write a function, a vector of " *
            "functions such as [sum, maximum], or a NamedTuple such as " *
            "(total = sum, top = maximum)."
    end
    @test msg(() -> across(:a, sum; names = 3)) ==
        "across: names must be a string. Got 3. Write names = \"{col}_{fn}\"."
    @test msg(() -> across(:a)) ==
        "across: needs the functions. Got :a. Write across(cols, fns), for example " *
        "across(:a, sum)."
    @test_throws MethodError across(:a, sum; foo = 1)
end

@testset "across in mutate" begin
    r = mutate(ta, across([:a, :b], each(sqrt)))
    @test names(r) == [B..., :a_sqrt, :b_sqrt]
    @test r.a_sqrt == [1.0, 2.0, 3.0] && r.b_sqrt == [3.0, 4.0, 5.0]
    @test r.a == ta.a && r.s === ta.s
    # names
    @test names(mutate(ta, across([:a, :b], each(sqrt); names = "{col}"))) == names(ta)
    @test mutate(ta, across([:a, :b], each(sqrt); names = "{col}")).a == [1.0, 2.0, 3.0]
    @test names(mutate(ta, across(:a, each(sqrt); names = "r_{col}_{fn}"))) ==
        [B..., :r_a_sqrt]
    r = mutate(ta, across(:a, x -> x; names = "{col}_copy"))
    @test names(r) == [B..., :a_copy]
    @test names(mutate(ta, across(:a, (up = each(abs), neg = x -> -x)))) ==
        [B..., :a_up, :a_neg]
    r = mutate(ta, across(:a, (up = each(abs), neg = x -> -x)))
    @test r.a_neg == [-1.0, -4.0, -9.0]
    @test names(mutate(ta, across([:a, :b], [cumsum, reverse]))) ==
        [B..., :a_cumsum, :a_reverse, :b_cumsum, :b_reverse]
    @test names(mutate(ta, across(:a, (; x = cumsum); names = "{fn}{col}"))) ==
        [B..., :xa]
    @test names(mutate(ta, across(:a, each(abs); names = "{col}{fn}{col}"))) ==
        [B..., :aabsa]
    @test names(mutate(ta, across(:a, cumsum; names = "total"))) == [B..., :total]
    @test names(mutate(ta, across(:a, cumsum; names = "{col} {fn} 日本"))) ==
        [B..., Symbol("a cumsum 日本")]
    # pickers
    @test names(mutate(ta, across(of_type(Real), cumsum))) ==
        [B..., :a_cumsum, :b_cumsum]
    @test names(mutate(ta, across(startswith("a"), cumsum))) == [B..., :a_cumsum]
    r = mutate(ta, across(except(:g, :s), cumsum))
    @test names(r) == [B..., :a_cumsum, :b_cumsum]
    r = mutate(ta, across(["b", "a"], cumsum))
    @test names(r) == [B..., :b_cumsum, :a_cumsum]
    @test names(mutate(ta, across([:a, :a], cumsum))) == [B..., :a_cumsum]
    @test names(mutate(ta, across(everything(), first))) ==
        [B..., :g_first, :a_first, :b_first, :s_first]
    # no column picked: the table stays as it is
    r = mutate(ta, across(of_type(Bool), cumsum))
    @test same_table(r, ta)
    r = mutate(ta, across(startswith("zz"), cumsum), c = :a)
    @test same_table(r, mutate(ta, c = :a))
    # across before the named specs, which can read its results
    r = mutate(ta, across([:a, :b], each(sqrt); names = "r_{col}"),
               z = [:r_a, :r_b] => (a, b) -> a .+ b)
    @test r.z == [4.0, 6.0, 8.0] && names(r) == [B..., :r_a, :r_b, :z]
    # even when it is written after them
    r = mutate(ta, z = :a => cumsum, across(everything(), first; names = "{col}_f"))
    @test names(r) == [B..., :g_f, :a_f, :b_f, :s_f, :z]
    # a later across sees an earlier across, not a named spec
    r = mutate(ta, across(:a, each(sqrt)),
               across(startswith("a"), cumsum; names = "c_{col}"))
    @test names(r) == [B..., :a_sqrt, :c_a, :c_a_sqrt]
    @test names(mutate(ta, across(startswith("z"), cumsum), z = :a => cumsum)) ==
        [B..., :z]
    # a result replaces the column in its place
    r = mutate(ta, across(:a, cumsum; names = "b"))
    @test names(r) == B && r.b == [1.0, 5.0, 14.0]
    # results are plain vectors of one type; scalars repeat
    r = mutate(ta, across(:a, first; names = "f"), across(:a, x -> missing; names = "m"))
    @test r.f == [1.0, 1.0, 1.0] && eltype(r.f) == Float64 && eltype(r.m) == Missing
    check_concrete_eltypes(mutate(ta, across(of_type(Real), [cumsum, first])))
    # forms agree; the input is unchanged
    check_forms_agree(mutate, ta, across(of_type(Real), each(sqrt)))
    check_forms_agree(mutate, ta, across(:a, cumsum), c = :b)
    check_input_unchanged(t -> mutate(t, across(of_type(Real), cumsum)), ta)
    # a table with no rows or no columns, other tables
    z = Table(; a = Float64[], b = Int[])
    r = mutate(z, across(everything(), cumsum))
    @test nrow(r) == 0 && names(r) == [:a, :b, :a_cumsum, :b_cumsum]
    @test eltype(r.b_cumsum) == Int
    @test names(mutate(Table(), across(everything(), cumsum))) == Symbol[]
    @test names(mutate((a = [1, 2],), across(:a, cumsum))) == [:a, :a_cumsum]
    @test mutate([(a = 1,), (a = 2,)], across(:a, cumsum)).a_cumsum == [1, 3]
    u = Table(; var"unit price" = [1, 2], 名前 = [3, 4])
    r = mutate(u, across(everything(), cumsum))
    @test names(r) == [Symbol("unit price"), :名前, Symbol("unit price_cumsum"),
                       :名前_cumsum]
    @test names(mutate(u, across(everything(), cumsum; names = "{col}!"))) ==
        [Symbol("unit price"), :名前, Symbol("unit price!"), :名前!]
    # errors
    @test msg(() -> mutate(ta, across(:zz, cumsum))) ==
        "mutate: column not found. Got :zz. Available columns: :g, :a, :b, :s."
    @test msg(() -> mutate(ta, across(:a, x -> x))) ==
        "mutate: a lambda or a function that holds values has no name. " *
        "Got names = \"{col}_{fn}\". " *
        "Name it in a NamedTuple such as (up = x -> x + 1,), or leave {fn} out of names."
    @test msg(() -> mutate(ta, across(:a, each(x -> x)))) ==
        "mutate: a lambda or a function that holds values has no name. " *
        "Got names = \"{col}_{fn}\". " *
        "Name it in a NamedTuple such as (up = x -> x + 1,), or leave {fn} out of names."
    @test msg(() -> mutate(ta, across(:a, cumsum; names = "{foo}"))) ==
        "mutate: the names template has an unknown part. Got {foo}. " *
        "Use {col} for the column and {fn} for the function."
    r = mutate(ta, across(:a, cumsum; names = "{col"))
    @test names(r) == [B..., Symbol("{col")]
    @test msg(() -> mutate(ta, across([:a, :b], cumsum; names = "same"))) ==
        "mutate: across makes two results with one name. Got :same. " *
        "Change names so that each column and function gets its own name, " *
        "for example \"{col}_{fn}\"."
    @test msg(() -> mutate(ta, across(:a, [cumsum, cumsum]))) ==
        "mutate: across makes two results with one name. Got :a_cumsum. " *
        "Change names so that each column and function gets its own name, " *
        "for example \"{col}_{fn}\"."
    @test msg(() -> mutate(ta, across(:a, cumsum; names = ""))) ==
        "mutate: a result name is empty. Got names = \"\". Write names = \"{col}_{fn}\"."
    @test msg(() -> mutate(ta, y = across(:a, cumsum))) ==
        "mutate: across makes its own names. Got y = across(…). " *
        "Write across(cols, fns) without a name; names = \"{col}_{fn}\" sets the names."
    @test msg(() -> mutate(ta, across(:a, x -> [1, 2]; names = "k"))) ==
        "mutate: a column has the wrong length. Got k has 2 rows, the table has 3. " *
        "Return a single value (repeated for every row) or exactly 3 values."
end

@testset "across on a grouped table" begin
    gt = group_by(ta, :g)
    r = mutate(gt, across(of_type(Real), cumsum))
    @test r isa GroupedTable
    @test r.a_cumsum == [1.0, 5.0, 9.0] && r.b_cumsum == [9.0, 25.0, 25.0]
    @test names(r) == [B..., :a_cumsum, :b_cumsum]
    # a picker leaves out the group columns
    @test names(mutate(gt, across(everything(), first))) ==
        [B..., :a_first, :b_first, :s_first]
    r = mutate(gt, across(except(:s), first))
    @test names(r) == [B..., :a_first, :b_first]
    @test names(mutate(gt, across(startswith("g"), first))) == B
    @test names(mutate(gt, across(of_type(String), first))) == [B..., :s_first]
    # a name you give is picked
    @test names(mutate(gt, across(:g, first))) == [B..., :g_first]
    @test mutate(gt, across(:g, first)).g_first == ["a", "a", "b"]
    @test msg(() -> mutate(gt, across(:g, first; names = "{col}"))) ==
        "mutate: a group column cannot be changed. Got :g. Changing it would move rows " *
        "between groups; call ungroup first, and group_by again afterwards."
    @test msg(() -> mutate(gt, across(:a, first; names = "g"))) ==
        "mutate: a group column cannot be changed. Got :g. Changing it would move rows " *
        "between groups; call ungroup first, and group_by again afterwards."
    # helpers per group
    r = mutate(gt, across(:a, (prev = lag, rank = min_rank, k = x -> ntile(x, 2))))
    @test isequal(r.a_prev, [missing, 1.0, missing]) && r.a_rank == [1, 2, 1]
    @test r.a_k == [1, 2, 1]
    # no groups, no rows
    z = group_by(Table(; g = String[], a = Float64[]), :g)
    r = mutate(z, across(everything(), cumsum))
    @test r isa GroupedTable && names(r) == [:g, :a, :a_cumsum]
    @test mutate(z, across(:g, length)) isa GroupedTable
    # forms and shared checks
    check_forms_agree(mutate, gt, across(of_type(Real), cumsum))
    check_grouped_input_unchanged(g -> mutate(g, across(of_type(Real), cumsum)), gt)
    check_concrete_eltypes(mutate(gt, across(of_type(Real), [cumsum, lag])))
    # the result is grouped like the input
    @test getfield(mutate(gt, across(:a, cumsum)), :keys) == [:g]
end

@testset "across where" begin
    @test msg(() -> where(ta, across(:a, sum))) ==
        "where: across is not available in a condition. " *
        "Got across(:a, sum; names = \"{col}_{fn}\"). Write one condition on all the " *
        "columns yourself, such as where(t, [:a, :b] => (a, b) -> (a .> 0) .& (b .> 0))."
    @test msg(() -> where(across(:a, sum))) == msg(() -> where(ta, across(:a, sum)))
end


@testset "mutate combines mixed numbers" begin
    t = Table(; a = [1, 2])
    r = mutate(t; x = :a => (a -> Any[1, 2.5]))
    @test r.x == [1.0, 2.5] && eltype(r.x) == Float64
    gt = group_by(Table(; g = [1, 2], a = [1, 2]), :g)
    r = mutate(gt; x = :a => (a -> a[1] == 1 ? [1] : [2.5]))
    @test r.x == [1.0, 2.5] && eltype(r.x) == Float64
    @test msg(() -> mutate(t; x = :a => (a -> Any[1, "a"]))) ==
        "mutate: a column mixes element types. Got x holds Int64 and String. " *
        "Give the column one element type, for example by converting the values."
    @test msg(() -> mutate(t; x = :a => (a -> Any[1, true]))) ==
        "mutate: a column mixes element types. Got x holds Int64 and Bool. " *
        "Give the column one element type, for example by converting the values."
    @test msg(() -> mutate(gt; x = :a => (a -> a[1] == 1 ? [1] : ["s"]))) ==
        "mutate: a column mixes element types. Got x holds Int64 in group g = 1 " *
        "and String in group g = 2. " *
        "Give the column one element type, for example by converting the values."
end

@testset "across in summarize" begin
    gt = group_by(ta, :g)
    r = summarize(gt, across([:a, :b], sum))
    @test r isa Table && names(r) == [:g, :a_sum, :b_sum]
    @test r.g == ["a", "b"] && r.a_sum == [5.0, 9.0] && r.b_sum == [25.0, 25.0]
    r = summarize(gt, across(of_type(Real), (lo = minimum, hi = maximum)))
    @test names(r) == [:g, :a_lo, :a_hi, :b_lo, :b_hi]
    @test r.a_hi == [4.0, 9.0] && r.b_lo == [9.0, 25.0]
    r = summarize(gt, across(everything(), first), n = t -> nrow(t))
    @test names(r) == [:g, :a_first, :b_first, :s_first, :n] && r.s_first == ["x", "z"]
    r = summarize(gt, across([:a, :b], [sum, length]; names = "{fn}_{col}"))
    @test names(r) == [:g, :sum_a, :length_a, :sum_b, :length_b] && r.length_a == [2, 1]
    @test names(summarize(gt, across(:a, sum; names = "total"))) == [:g, :total]
    # ungrouped: one row
    r = summarize(ta, across(of_type(Real), [sum, maximum]))
    @test nrow(r) == 1 && names(r) == [:a_sum, :a_maximum, :b_sum, :b_maximum]
    # across reads the table, not earlier results
    r = summarize(ta, a = :a => sum, across(:a, sum; names = "again"))
    @test names(r) == [:again, :a] && r.again == [14.0] && r.a == [14.0]
    # a group column that is named is picked as any column
    @test summarize(gt, across(:g, first)).g_first == ["a", "b"]
    @test msg(() -> summarize(gt, across(:g, first; names = "{col}"))) ==
        "summarize: a result column has the name of a group column. Got :g. " *
        "Give the result another name, for example total = ..., or call ungroup first."
    # a function that gives more than one value
    @test msg(() -> summarize(gt, across(:a, cumsum))) ==
        "summarize: a result must be a single value per group. " *
        "Got a_cumsum gave a vector " *
        "of 2 values in group g = \"a\". Reduce it, for example with sum or first, " *
        "or use mutate to keep one value per row."
    # nothing picked
    @test msg(() -> summarize(ta, across(of_type(Bool), sum))) ==
        "summarize: no summaries. Got an across that picks no column. " *
        "Write name = :col => f, for example summarize(t; total = :x => sum). " *
        "Check the picker of across."
    @test summarize(ta, across(of_type(Bool), sum), n = t -> nrow(t)).n == [3]
    @test msg(() -> summarize(ta, across(:a, sum; names = "k"), k = 1)) ==
        "summarize: two results have one name. Got :k. " *
        "Give each result its own name; across names are set with names = \"…\"."
    @test msg(() -> summarize(ta, across([:a, :b], sum; names = "k"))) ==
        "summarize: across makes two results with one name. Got :k. " *
        "Change names so that each column and function gets its own name, " *
        "for example \"{col}_{fn}\"."
    @test msg(() -> summarize(ta, across(:a, x -> 1))) ==
        "summarize: a lambda or a function that holds values has no name. " *
        "Got names = \"{col}_{fn}\". " *
        "Name it in a NamedTuple such as (up = x -> x + 1,), or leave {fn} out of names."
    @test msg(() -> summarize(ta, across(:zz, sum))) ==
        "summarize: column not found. Got :zz. Available columns: :g, :a, :b, :s."
    @test summarize(ta, across(:a, x -> 1; names = "one")).one == [1]
    # no rows
    z = Table(; a = Float64[], b = Int[])
    @test summarize(z, across(everything(), length)).a_length == [0]
    zg = group_by(Table(; g = Int[], a = Float64[]), :g)
    r = summarize(zg, across(:a, sum))
    @test nrow(r) == 0 && names(r) == [:g, :a_sum]
    # fast paths still apply: the same as the named form
    big = Table(; g = repeat(1:7, 30), x = collect(1:210), y = repeat([1.5, 2.5], 105))
    gb = group_by(big, :g)
    @test same_table(summarize(gb, across([:x, :y], [sum, maximum])),
                     summarize(gb, x_sum = :x => sum, x_maximum = :x => maximum,
                               y_sum = :y => sum, y_maximum = :y => maximum))
    # forms and shared checks
    check_forms_agree(summarize, gt, across(of_type(Real), sum))
    check_forms_agree(summarize, ta, across(of_type(Real), sum), n = t -> nrow(t))
    check_grouped_input_unchanged(g -> summarize(g, across(of_type(Real), sum)), gt)
    check_concrete_eltypes(summarize(gt, across(of_type(Real), [sum, maximum])))
    check_input_unchanged(t -> summarize(t, across(of_type(Real), sum)), ta)
end

@testset "across in macros" begin
    gt = group_by(ta, :g)
    y = @check_macro(mutate(ta, across([:a, :b], each(sqrt))),
                     @mutate(ta, across([a, b], each(sqrt))))
    @test names(y) == [B..., :a_sqrt, :b_sqrt]
    y = @check_macro(mutate(ta, across(of_type(Real), cumsum; names = "c_{col}")),
                     @mutate(ta, across(of_type(Real), cumsum; names = "c_{col}")))
    @test names(y) == [B..., :c_a, :c_b]
    @check_macro(mutate(ta, across(:a, cumsum), z = :b => cumsum),
                 @mutate(ta, across(a, cumsum), z = cumsum(b)))
    @check_macro(mutate(ta, across(except(:g), first)), @mutate(ta, across(-g, first)))
    @check_macro(mutate(ta, across([:a, :b], cumsum)),
                 @mutate(ta, across([:a, :b], cumsum)))
    @check_macro(mutate(ta, across(startswith("a"), cumsum)),
                 @mutate(ta, across(startswith("a"), cumsum)))
    @check_macro(summarize(gt, across(of_type(Real), sum)),
                 @summarize(gt, across(of_type(Real), sum)))
    @check_macro(summarize(gt, across(everything(), first), n = t -> nrow(t)),
                 @summarize(gt, across(everything(), first), n = n()))
    @check_macro(summarize(ta, across(:a, (lo = minimum, hi = maximum))),
                 @summarize(ta, across(a, (lo = minimum, hi = maximum))))
    # a later specification can read the results of across
    y = @mutate(ta, across([a, b], each(sqrt); names = "r_{col}"), z = r_a + r_b)
    @test y.z == [4.0, 6.0, 8.0]
    y = @mutate(ta, across([a, b], each(sqrt); names = "r_{col}"), z = :r_a)
    @test y.z == [1.0, 2.0, 3.0]
    y = @mutate(gt, across(of_type(Real), cumsum; names = "c_{col}"), d = c_a * 2)
    @test y.d == [2.0, 10.0, 18.0]
    # variables in the picker and in fns
    cols = [:a, :b]
    f = each(abs)
    @test names(@mutate(ta, across(cols, f))) == [B..., :a_abs, :b_abs]
    @test names(@mutate(ta, across($cols, $f))) == [B..., :a_abs, :b_abs]
    pred = startswith("b")
    @test names(@mutate(ta, across($pred, cumsum))) == [B..., :b_cumsum]
    tpl = "{col}_k"
    @test names(@mutate(ta, across(a, cumsum; names = tpl))) == [B..., :a_k]
    @test names(@mutate(ta, across(a, cumsum; names = $tpl))) == [B..., :a_k]
    # fns are plain Julia: a column named sum is not read
    ts = Table(; sum = [1, 2], a = [1, 2])
    @test @summarize(ts, across(a, sum)).a_sum == [3]
    # TableOps.across is also recognised; the pipe form works
    @test names(@mutate(ta, TableOps.across(a, cumsum))) == [B..., :a_cumsum]
    @test names(ta |> @mutate(across(a, cumsum))) == [B..., :a_cumsum]
    @test names(gt |> @summarize(across(a, sum))) == [:g, :a_sum]
    # errors
    @test msg(() -> macroexpand(@__MODULE__, :(@mutate(ta, z = a, across(b, cumsum))))) ==
        "@mutate: across must come before the named specifications. " *
        "Got across(b, cumsum). Move it first; it picks columns before they run. " *
        "To pick the columns they make, call @mutate again."
    @test msg(() -> macroexpand(@__MODULE__, :(@where(ta, across(a, cumsum))))) ==
        "@where: across is not available in a condition. Got across(…). " *
        "Write the conditions on the columns yourself."
    @test msg(() -> macroexpand(@__MODULE__, :(@mutate(ta, across(a))))) ==
        "@mutate: across takes the columns and the functions. Got across(a). " *
        "Write across(cols, fns) or across(cols, fns; names = \"{col}_{fn}\")."
    @test msg(() -> macroexpand(@__MODULE__, :(@mutate(ta, across(a, cumsum; foo = 1))))) ==
        "@mutate: across has no keyword foo. Got across(a, cumsum; foo = 1). " *
        "The only keyword is names, for example names = \"{col}_{fn}\"."
    @test msg(() -> @mutate(ta, y = across(a, cumsum))) ==
        "mutate: across makes its own names. Got y = across(…). " *
        "Write across(cols, fns) without a name; names = \"{col}_{fn}\" sets the names."
    @test msg(() -> @mutate(ta, across(zz, cumsum))) ==
        "mutate: a name is neither a column nor a variable. Got :zz. " *
        "Available columns: :g, :a, :b, :s. To use a variable, define it before this call."
end

@testset "across reads the columns as they were before it" begin
    t = Table(; a = [1.0, 4.0, 9.0])
    r = mutate(t, across(:a, (a = cumsum, k = sum); names = "{fn}"))
    @test r.a == [1.0, 5.0, 14.0] && r.k == [14.0, 14.0, 14.0]
    r = mutate(t, across(:a, (a = cumsum, b = x -> x .* 2); names = "{fn}"))
    @test r.b == [2.0, 8.0, 18.0]
    gt = group_by(Table(; g = [1, 1, 2], a = [1.0, 4.0, 9.0]), :g)
    r = mutate(gt, across(:a, (a = cumsum, k = sum); names = "{fn}"))
    @test r.a == [1.0, 5.0, 9.0] && r.k == [5.0, 5.0, 9.0]
    # a later across and named specs still see the results
    r = mutate(t, across(:a, (a = cumsum,); names = "{fn}"),
               across(:a, (k = sum,); names = "{fn}"))
    @test r.k == [20.0, 20.0, 20.0]
end

@testset "across cannot change a group column, also with no groups" begin
    z = group_by(Table(; g = Int[], a = Float64[]), :g)
    @test msg(() -> mutate(z, across(:a, cumsum; names = "g"))) ==
        "mutate: a group column cannot be changed. Got :g. Changing it would move rows " *
        "between groups; call ungroup first, and group_by again afterwards."
end

@testset "across in macros, review" begin
    t = Table(; a = [1.0, 4.0, 9.0])
    z_a_cumsum = 100.0
    y = @mutate(t, across(a, cumsum), across(startswith("a"), each(abs); names = "z_{col}"),
                w = z_a_cumsum)
    @test y.w == [1.0, 5.0, 14.0]
    y = @mutate(t, across(a, cumsum), across(startswith("a"), each(abs);
                names = "z_{col}"), w = z_a_cumsum + 1)
    @test y.w == [2.0, 6.0, 15.0]
    gt = group_by(Table(; g = [1, 1, 2], a = [1.0, 4.0, 9.0]), :g)
    y = @mutate(gt, across(a, cumsum), w = a_cumsum * 2)
    @test y isa GroupedTable && y.w == [2.0, 10.0, 18.0]
    @test (t |> @mutate(across(a, cumsum), w = a_cumsum)).w == [1.0, 5.0, 14.0]
    @test names(@mutate(t, across(a, cumsum), across(a_cumsum, cumsum))) ==
        [:a, :a_cumsum, :a_cumsum_cumsum]
    # summarize: a name across makes is no variable
    a_sum = 7.0
    @test msg(() -> @summarize(t, across(a, sum), z = a_sum + 1)) ==
        "@summarize: a specification reads a name that across makes. Got a_sum. " *
        "Specifications are independent, so a bare name cannot read what across " *
        "makes. Write \$a_sum for the variable a_sum, or compute the value again."
    @test @summarize(t, across(a, sum), z = $a_sum + 1).z == [8.0]
    @test msg(() -> @summarize(t, across(a, sum), z = a_sum)) ==
        "@summarize: a specification reads a name that across makes. Got a_sum. " *
        "Specifications are independent, so a bare name cannot read what across " *
        "makes. Write \$a_sum for the variable a_sum, or compute the value again."
    @test @summarize(t, across(a, sum), z = n()).z == [3]
    # an across after a named spec reorders the result: an error
    late = :(@summarize(t, z = sum(a), across(a, sum)))
    @test msg(() -> macroexpand(@__MODULE__, late)) ==
        "@summarize: across must come before the named specifications. " *
        "Got across(a, sum). Move it first, so that the results keep the written order."
end

@testset "function labels" begin
    @test TableOps._label(cumsum) == "cumsum"
    @test TableOps._label(+) == "+"
    @test TableOps._label(sum) == "sum"
    @test TableOps._label(each(sqrt)) == "sqrt"
    for f in (cumsum ∘ identity, Base.Fix2(+, 1), Returns(1), x -> x)
        @test TableOps._label(f) === nothing
    end
    t = Table(; a = [1.0, 2.0])
    @test msg(() -> mutate(t, across(:a, cumsum ∘ identity))) ==
        "mutate: a lambda or a function that holds values has no name. " *
        "Got names = \"{col}_{fn}\". " *
        "Name it in a NamedTuple such as (up = x -> x + 1,), or leave {fn} out of names."
    fns = (c = cumsum ∘ identity, p = Base.Fix2(getindex, 1))
    @test names(mutate(t, across(:a, fns))) ==
        [:a, :a_c, :a_p]
    @test names(mutate(t, across(:a, Returns(1); names = "one"))) == [:a, :one]
end

@testset "across refuses whole-column tests and in-place functions" begin
    t = Table(; a = [3.0, missing, 1.0], b = [0, 0, 0])
    whole = "across: ismissing works on one value, not a whole column. Got ismissing. " *
        "Write each(ismissing) to apply it to each value."
    @test msg(() -> mutate(t, across([:a, :b], ismissing))) == whole
    @test msg(() -> @mutate(t, across([a, b], ismissing))) == whole
    @test msg(() -> summarize(t, across(:a, ismissing))) == whole
    @test msg(() -> @summarize(t, across(a, ismissing))) == whole
    @test msg(() -> mutate(t, across(:a, [sum, ismissing]))) == whole
    @test msg(() -> mutate(t, across(:a, (n = length, m = ismissing)))) == whole
    @test mutate(t, across(:a, each(ismissing))).a_ismissing == [false, true, false]
    @test @mutate(t, across(a, each(ismissing))).a_ismissing == [false, true, false]
    @test summarize(t, across(:b, [sum, maximum])).b_sum == [0]
    @test msg(() -> mutate(t, across(:a, string))) ==
        "across: string works on one value, not a whole column. Got string. " *
        "Write each(string) to apply it to each value."
    @test TableOps._checkfn(max) === nothing && TableOps._checkfn(sum) === nothing
    u = Table(; a = [3, 1, 2])
    bang = "across: sort! changes its argument, the input table would change. " *
        "Got sort!. Write sort or a function that returns a new vector."
    @test msg(() -> mutate(u, across(:a, sort!; names = "s"))) == bang
    @test msg(() -> @mutate(u, across(a, sort!; names = "s"))) == bang
    @test msg(() -> summarize(u, across(:a, sort!; names = "s"))) == bang
    @test msg(() -> mutate(u, across(:a, [cumsum, sort!]))) == bang
    @test getfield(u, :columns)[1] == [3, 1, 2]
    @test mutate(u, across(:a, sort; names = "s")).s == [1, 2, 3]
end

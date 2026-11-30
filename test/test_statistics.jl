using Test, TableOps, StableRNGs
using Statistics
isdefined(@__MODULE__, :same_table) || include("checks.jl")
isdefined(@__MODULE__, :um) || (um(T) = Union{Missing,T})

# Only the tests depend on Statistics.
st_q9(x) = quantile(x, 0.9)
st_funcs() = (mean, var, std, median, st_q9)

function st_columns(rng, n)
    pool = [-0.0, 0.0, 1.0, NaN, Inf, -Inf]
    mpool = um(Float64)[pool..., missing]
    Dict{Symbol,Vector}(
        :f64 => [Base.rand(rng) for _ in 1:n],
        :int => [Base.rand(rng, -9:9) for _ in 1:n],
        :mf => um(Float64)[Base.rand(rng) < 0.05 ? missing : Base.rand(rng) for _ in 1:n],
        :mf0 => um(Float64)[Base.rand(rng) for _ in 1:n],
        :pool => Float64[pool[Base.rand(rng, 1:6)] for _ in 1:n],
        :mpool => um(Float64)[mpool[Base.rand(rng, 1:7)] for _ in 1:n],
        :nan => [Base.rand(rng) < 0.03 ? NaN : Base.rand(rng) for _ in 1:n],
        :allmiss => um(Float64)[missing for _ in 1:n])
end

# Other element types: one-row groups and one group.
function st_extra(rng, n)
    Dict{Symbol,Vector}(
        :i8 => Int8[Base.rand(rng, -128:127) for _ in 1:n],
        :bool => [Base.rand(rng) < 0.5 for _ in 1:n],
        :mint => um(Int)[Base.rand(rng) < 0.05 ? missing : Base.rand(rng, 1:9)
                         for _ in 1:n],
        :mint0 => um(Int)[Base.rand(rng, 1:9) for _ in 1:n])
end

# The rows of each group, in summarize's group order.
function st_groups(keycols, srt)
    rows = Dict{Any,Vector{Int}}()
    ks = [Tuple(c[i] for c in keycols) for i in eachindex(first(keycols))]
    for (i, k) in enumerate(ks)
        push!(get!(rows, k, Int[]), i)
    end
    [rows[k] for k in (srt ? sort(collect(keys(rows))) : unique(ks))]
end

st_try(f) = try f() catch e e end

# The general path hands f a view, so check both.
function st_ref(f, v, rows)
    g = v[rows]
    (st_try(() -> f(g)), st_try(() -> f(view(g, 1:length(g)))))
end

# Groups where a view and a Vector differ.
const ST_VIEW_DIFF = isdefined(@__MODULE__, :ST_VIEW_DIFF) ? ST_VIEW_DIFF : Ref(0)

function st_same(a, b)
    typeof(a) === typeof(b) && isequal(a, b)
end

function st_check(f, keycols, vals, srt; lambda = false)
    knames = [Symbol(:k, i) for i in eachindex(keycols)]
    t = Table(; zip((knames..., :x), (keycols..., vals))...)
    gt = group_by(t, knames...; sort = srt)
    groups = st_groups(keycols, srt)
    refs = [st_ref(f, vals, rows) for rows in groups]
    for (a, b) in refs
        st_same(a, b) || (ST_VIEW_DIFF[] += 1)
    end
    ref = first.(refs)
    bad = findfirst(r -> r isa Exception, ref)
    if bad !== nothing
        e = st_try(() -> summarize(gt; m = :x => f))
        @test typeof(e) === typeof(ref[bad])
        ref[bad] isa ArgumentError && @test e.msg == ref[bad].msg
        return
    end
    r = check_grouped_input_unchanged(g -> summarize(g; m = :x => f), gt)
    @test nrow(r) == length(groups)
    for (i, kc) in enumerate(keycols)
        @test getproperty(r, knames[i]) == [kc[rows[1]] for rows in groups]
    end
    Ts = Set(Type[typeof(x) for x in ref if !(x isa Missing)])
    E = isempty(Ts) ? Missing : reduce(promote_type, Ts)
    expect = any(x -> x isa Missing, ref) ? (E === Missing ? Missing : um(E)) : E
    @test eltype(r.m) === expect
    lambda && @test eltype(r.m) === eltype(summarize(gt; m = :x => (x -> f(x))).m)
    for (a, x) in zip(r.m, ref)
        @test isequal(a, x)
        @test typeof(a) === (x isa Missing ? Missing : E)
    end
    check_concrete_eltypes(r)
    @test same_table(r, check_forms_agree(summarize, gt; m = :x => f))
    @test same_table(r, gt |> summarize(m = :x => f))
end

@testset "statistics: random tables against Statistics" begin
    rng = StableRNG(52)
    n = 160
    cols = st_columns(rng, n)
    k1 = [Base.rand(rng, 1:20) for _ in 1:n]
    a, b = [Base.rand(rng, 1:4) for _ in 1:n], [Base.rand(rng, 1:5) for _ in 1:n]
    distinct_keys = collect(1:n)
    extra = st_extra(rng, n)
    @test any(ismissing, extra[:mint])
    for f in st_funcs(), (name, c) in cols, srt in (true, false)
        lam = name in (:f64, :mf)
        st_check(f, (k1,), c, srt; lambda = lam)
        name == :int || st_check(f, (a, b), c, srt; lambda = lam)
    end
    # one-row groups: the variance of one value is NaN
    for f in st_funcs(), cname in (:f64, :int, :mf)
        st_check(f, (distinct_keys,), cols[cname], true)
    end
    for f in st_funcs(), (_, c) in extra
        st_check(f, (distinct_keys,), c, true)
    end
    # one group
    for f in st_funcs(), cname in (:f64, :int, :pool)
        st_check(f, (ones(Int, n),), cols[cname], true)
    end
    for f in st_funcs(), (_, c) in extra
        st_check(f, (ones(Int, n),), c, true)
    end
end

# Groups beyond the block size of Base's summation.
@testset "statistics: large groups" begin
    rng = StableRNG(53)
    n = 12000
    cols = Dict{Symbol,Vector}(
        :f64 => [Base.rand(rng) for _ in 1:n],
        :f32 => Float32[Base.rand(rng) for _ in 1:n],
        :mf => um(Float64)[Base.rand(rng) for _ in 1:n],
        :pool => Float64[[-0.0, 0.0, 1.0, NaN, Inf, -Inf][Base.rand(rng, 1:6)]
                         for _ in 1:n])
    k1 = [Base.rand(rng, 1:2) for _ in 1:n]
    k2, k3 = [Base.rand(rng, 1:2) for _ in 1:n], [Base.rand(rng, 1:2) for _ in 1:n]
    cols[:mf][findfirst(==(1), k1)] = missing
    @test all(g -> length(g) > 1024, st_groups((k1,), true))
    @test all(g -> length(g) > 1024, st_groups((k1, k2, k3), true))
    for ks in ((k1,), (k1, k2, k3))
        has = [any(ismissing, cols[:mf][rows]) for rows in st_groups(ks, true)]
        @test any(has) && !all(has)
    end
    for f in st_funcs(), (_, c) in cols, srt in (true, false)
        st_check(f, (k1,), c, srt)
        st_check(f, (k1, k2, k3), c, srt)
    end
end

@testset "statistics: the view and the Vector agree" begin
    @test ST_VIEW_DIFF[] == 0
end

@testset "statistics: hand-written cases" begin
    t = Table(; g = ["a", "b", "a", "b", "a"], x = [1.0, 2.0, 3.0, 4.0, 8.0])
    gt = group_by(t, :g)
    r = summarize(gt; m = :x => mean, v = :x => var, s = :x => std, d = :x => median,
                  q = :x => (x -> quantile(x, 0.25)))
    @test r.g == ["a", "b"]
    @test r.m == [4.0, 3.0] && r.v == [13.0, 2.0]
    @test r.s == [sqrt(13.0), sqrt(2.0)] && r.d == [3.0, 3.0] && r.q == [2.0, 2.5]
    @test all(c -> eltype(c) === Float64, (r.m, r.v, r.s, r.d, r.q))
    check_grouped_input_unchanged(g -> summarize(g; m = :x => mean), gt)
    check_input_unchanged(tg -> summarize(tg; m = :x => median), t)
    ti = group_by(Table(; g = [1, 1, 1, 2, 2], x = [1, 2, 3, 4, 5]), :g)
    r = summarize(ti; m = :x => mean, d = :x => median, v = :x => var)
    @test r.m == [2.0, 4.5] && r.d == [2.0, 4.5] && r.v == [1.0, 0.5]
    @test eltype(r.m) === Float64 && eltype(r.d) === Float64 && eltype(r.v) === Float64
    r = summarize(group_by(Table(; g = [1, 1, 2], x = Float32[1, 2, 4]), :g);
                  m = :x => mean, s = :x => std, d = :x => median)
    @test r.m == Float32[1.5, 4] && r.s[1] == sqrt(0.5f0)
    @test eltype(r.m) === Float32 && eltype(r.s) === Float32 && eltype(r.d) === Float32
    @test isnan(r.s[2]) && r.d == Float32[1.5, 4]
    r = summarize(group_by(Table(; g = [1, 1, 2], x = [true, false, true]), :g);
                  m = :x => mean)
    @test r.m == [0.5, 1.0] && eltype(r.m) === Float64
    # one-row groups
    r = summarize(group_by(Table(; g = [1, 2], x = [5.0, 7.0]), :g);
                  m = :x => mean, v = :x => var, s = :x => std, d = :x => median)
    @test r.m == [5.0, 7.0] && r.d == [5.0, 7.0]
    @test all(isnan, r.v) && all(isnan, r.s)
    # missing propagates; skipmissing is the user's choice
    tm = group_by(Table(; g = [1, 1, 2, 2], x = [1.0, missing, 3.0, 4.0]), :g)
    r = summarize(tm; m = :x => mean, d = :x => median, v = :x => var)
    @test isequal(r.m, [missing, 3.5]) && isequal(r.d, [missing, 3.5])
    @test isequal(r.v, [missing, 0.5])
    @test eltype(r.m) === um(Float64) && eltype(r.d) === um(Float64)
    r = summarize(tm; m = :x => (x -> mean(skipmissing(x))))
    @test r.m == [1.0, 3.5] && eltype(r.m) === Float64
    r = summarize(group_by(Table(; g = [1, 2], x = um(Float64)[missing, missing]), :g);
                  m = :x => mean)
    @test eltype(r.m) === Missing && isequal(r.m, [missing, missing])
    @test summarize(Table(; x = um(Float64)[1.0, 2.0]); m = :x => mean).m == [1.5]
    # NaN, Inf and the sign of zero
    tn = group_by(Table(; g = [1, 1, 2, 2, 3, 3, 4, 4],
                        x = [NaN, 1.0, Inf, 1.0, Inf, -Inf, -0.0, -0.0]), :g)
    r = summarize(tn; m = :x => mean, v = :x => var)
    @test isequal(r.m, [NaN, Inf, NaN, -0.0]) && isequal(r.v, [NaN, NaN, NaN, 0.0])
    # Statistics refuses quantiles of missing and NaN
    q5(x) = quantile(x, 0.5)
    for (tt, bad) in ((tm, um(Float64)[1.0, missing]), (tn, [NaN, 1.0]))
        e = msg(() -> quantile(bad, 0.5))
        @test e !== nothing && msg(() -> summarize(tt; q = :x => q5)) == e
    end
    # group order and several keys
    t2 = Table(; a = [2, 1, 2, 1], b = ["x", "y", "y", "y"], x = [1.0, 2.0, 5.0, 4.0])
    r = summarize(group_by(t2, :a, :b); m = :x => mean)
    @test r.a == [1, 2, 2] && r.b == ["y", "x", "y"] && r.m == [3.0, 1.0, 5.0]
    r = summarize(group_by(t2, :a, :b; sort = false); m = :x => mean)
    @test r.a == [2, 1, 2] && r.b == ["x", "y", "y"] && r.m == [1.0, 3.0, 5.0]
end

@testset "statistics: tables with no rows and ungrouped tables" begin
    r = summarize(Table(; x = [1.0, 2.0, 4.0]); m = :x => mean, d = :x => median,
                  v = :x => var, s = :x => std)
    @test nrow(r) == 1 && r.m == [7 / 3] && r.d == [2.0]
    @test r.v == [var([1.0, 2.0, 4.0])] && r.s == [std([1.0, 2.0, 4.0])]
    @test summarize(Table(; x = [3]); m = :x => mean, v = :x => var).m == [3.0]
    @test isnan(summarize(Table(; x = [3]); v = :x => var).v[1])
    for T in (Float64, Float32, Int, Bool), f in (mean, var, std)
        r = summarize(Table(; x = T[]); m = :x => f)
        e = f(T[])
        @test nrow(r) == 1 && typeof(r.m[1]) === typeof(e) && isequal(r.m[1], e)
        @test eltype(r.m) === typeof(e)
    end
    r = summarize(Table(; x = um(Float64)[]); m = :x => mean)
    @test isequal(r.m, [mean(um(Float64)[])])
    for f in (median, st_q9)
        @test_throws ArgumentError f(Float64[])
        e = st_try(() -> summarize(Table(; x = Float64[]); m = :x => f))
        @test e isa ArgumentError
        @test occursin("a function failed on a table with no rows", e.msg)
        @test occursin("m on x", e.msg)
    end
    # a grouped table with no rows has no groups
    z = group_by(Table(; g = Int[], x = Float64[]), :g)
    for f in st_funcs()
        r = summarize(z; m = :x => f)
        @test nrow(r) == 0 && names(r) == [:g, :m]
        @test eltype(r.g) === Int && eltype(r.m) === Missing
    end
    r = summarize(where(group_by(Table(; g = [1, 2], x = [1.0, 2.0]), :g),
                        :x => each(>(5))); m = :x => mean)
    @test nrow(r) == 0 && names(r) == [:g, :m]
    # a table without a group column and Tables.jl sources
    @test summarize((x = [1.0, 2.0],); m = :x => mean).m == [1.5]
    @test summarize(group_by((g = [1, 1, 2], x = [1, 2, 3]), :g); m = :x => mean).m ==
        [1.5, 3.0]
    @test summarize(Table(; x = [1, 2]); m = :x => mean, n = :x => length).n == [2]
end

@testset "statistics: the other verbs call the same functions" begin
    t = Table(; g = [1, 1, 2], x = [1.0, 2.0, 6.0])
    r = mutate(group_by(t, :g); m = :x => mean)
    @test r.m == [1.5, 1.5, 6.0]
    @test summarize(t; m = :x => mean).m == [3.0]
end

# With Statistics loaded the row indices must stay typed.
@testset "statistics: _minmax_rows return type is inferred" begin
    m = Table(; x = Union{Missing,Int}[3, 1, 2, 1, missing], i = [1, 2, 3, 4, 5])
    @test @inferred(TableOps._minmax_rows(:slice_min, m, :x, 2, true, false)) == [2, 4]
    @test @inferred(TableOps._minmax_rows(:slice_max, m, :x, 3, false, true)) == [1, 3, 2]
    @test @inferred(TableOps._minmax_rows(:slice_min, m, :x, 1, false, false)) == [2]
    p = Table(; x = [2.0, 1.0, 1.0, 3.0])
    @test @inferred(TableOps._minmax_rows(:slice_min, p, :x, 1, true, false)) == [2, 3]
    @test @inferred(TableOps._minmax_rows(:slice_max, p, :x, 1, true, true)) == [4]
end

using Test, TableOps, StableRNGs
import Tables
isdefined(@__MODULE__, :same_table) || include("checks.jl")
isdefined(@__MODULE__, :gf) || (gf(x, f) = getfield(x, f))

@testset "GroupIndex" begin
    G = TableOps.GroupIndex
    g = G([2, 1, 2, 3, 1], 3)
    @test gf(g, :codes) == [2, 1, 2, 3, 1] && gf(g, :ngroups) == 3
    @test gf(g, :perm) == [2, 5, 1, 3, 4]              # stable: rows 2,5 | 1,3 | 4
    @test gf(g, :starts) == [1, 3, 5, 6]
    @test all(k -> g.perm[g.starts[k]] == findfirst(==(k), g.codes), 1:3)   # first row
    @test all(k -> g.perm[g.starts[k]:g.starts[k+1]-1] == findall(==(k), g.codes), 1:3)
    single = G([1, 1, 1], 1)
    @test gf(single, :perm) == [1, 2, 3] && gf(single, :starts) == [1, 4]
    nogroup = G(Int[], 0)
    @test gf(nogroup, :perm) == Int[] && gf(nogroup, :starts) == [1]
    @test gf(nogroup, :ngroups) == 0
    gap = G([3, 3], 3)                                  # groups 1 and 2 have no rows
    @test gf(gap, :starts) == [1, 1, 1, 3] && gf(gap, :perm) == [1, 2]
    @test gf(G([1], 1), :starts) == [1, 2]
    @test_throws BoundsError G([0, 1], 1)
    @test_throws BoundsError G([1, 2], 1)
    @test_throws BoundsError G([-1, 1], 1)
    @test_throws BoundsError G([1], 0)
    @test_throws BoundsError G([typemax(Int)], 1)
    e = try G([1, 5], 2) catch err err end
    @test e isa BoundsError && e.a == 1:2 && e.i == 5
    @test @inferred(G([2, 1, 2], 2)) isa G
    @test isconcretetype(G) && all(isconcretetype, fieldtypes(G))
    rng = StableRNG(21); n = 1000
    codes = [Base.rand(rng, 1:17) for _ in 1:n]         # reference: a loop and a Dict
    d = Dict{Int,Vector{Int}}()
    for (i, c) in enumerate(codes)
        push!(get!(d, c, Int[]), i)
    end
    saved = copy(codes)
    gi = G(codes, 17)
    @test codes == saved
    @test gi.perm == reduce(vcat, [d[k] for k in 1:17])
    @test diff(gi.starts) == [length(d[k]) for k in 1:17]
    @test gi.starts[1] == 1 && gi.starts[end] == n + 1
    ge = G(codes, 20)                                   # groups 18 to 20 are empty
    @test ge.perm == gi.perm && ge.starts[end] == n + 1
    @test diff(ge.starts) == [[length(d[k]) for k in 1:17]; 0; 0; 0]
end

ek(cols...; sort) = TableOps.encode_keys(AbstractVector[cols...]; sort)
isdefined(@__MODULE__, :um) || (um(T) = Union{Missing,T})

@testset "encode_keys single column" begin
    @test ek([3, 1, 3, 2, 1]; sort = true) == ([3, 1, 3, 2, 1], 3, [2, 4, 1])
    @test ek([3, 1, 3, 2, 1]; sort = false) == ([1, 2, 1, 3, 2], 3, [1, 2, 4])
    @test ek(["b", "a", "b"]; sort = true) == ([2, 1, 2], 2, [2, 1])
    @test ek(["b", "a", "b"]; sort = false) == ([1, 2, 1], 2, [1, 2])
    @test ek(um(Int)[2, missing, 1, missing]; sort = true) == ([2, 3, 1, 3], 3, [3, 1, 2])
    @test ek(um(Int)[2, missing, 1, missing]; sort = false) == ([1, 2, 3, 2], 3, [1, 2, 3])
    @test ek([NaN, 0.0, -0.0, NaN, 1.0]; sort = true) == ([3, 1, 1, 3, 2], 3, [2, 5, 1])
    @test ek([NaN, 0.0, -0.0, NaN, 1.0]; sort = false) == ([1, 2, 2, 1, 3], 3, [1, 2, 5])
    @test ek(um(Float64)[NaN, missing, 1.0]; sort = true) == ([2, 3, 1], 3, [3, 1, 2])
    @test ek([true, false, true]; sort = true) == ([2, 1, 2], 2, [2, 1])
    @test ek(Int[]; sort = true) == (Int[], 0, Int[])
    @test ek(String[]; sort = false) == (Int[], 0, Int[])
    @test ek([7]; sort = true) == ([1], 1, [1])
    @test ek(um(Int)[missing, missing]; sort = true) == ([1, 1], 1, [1])
    @test ek([missing, missing]; sort = false) == ([1, 1], 1, [1])
    # integer extremes and wide ranges
    @test ek([10^12, 1, 10^12]; sort = true) == ([2, 1, 2], 2, [2, 1])
    @test ek(Int8[127, -128, 127]; sort = true) == ([2, 1, 2], 2, [2, 1])
    @test ek([typemax(UInt64), UInt64(0)]; sort = true) == ([2, 1], 2, [2, 1])
    @test ek([typemin(Int), typemax(Int)]; sort = false) == ([1, 2], 2, [1, 2])
    for col in (Int8[5, -3, 5, 0], [5, -3, 5, 0], UInt8[5, 3, 5, 0],
                um(Int)[5, missing, 5, 0], [true, false, true, true])
        @test TableOps._codes_dict(col) == TableOps._codes(col)
    end
    @test TableOps._codes_table([5, 3, 5, 9], 3, 9) == ([1, 2, 1, 3], 3)
    # keys with no order still hash
    @test ek(Any[1, 1.0, "a"]; sort = false) == ([1, 1, 2], 2, [1, 3])
    @test ek([[1], [1], [2]]; sort = false) == ([1, 1, 2], 2, [1, 3])
    zs = Complex{Float64}[complex(0.0, 0.0), complex(-0.0, 0.0), complex(0.0, -0.0),
                          complex(-0.0, -0.0), complex(1.0, 0.0)]
    # -0.0 inside a Complex is 0.0
    @test ek(zs; sort = false) == ([1, 1, 1, 1, 2], 2, [1, 5])
    @test ek(Union{Bool,Int}[true, 1]; sort = false) == ([1, 1], 1, [1])
    @test TableOps._codes_dict(Union{Bool,Int}[true, 1]) == ([1, 1], 1)
    # table path: wrapping index at the integer type ends
    wraps = ([typemax(UInt64), typemax(UInt64) - 1, typemax(UInt64)],
             [typemin(Int), typemin(Int) + 1, typemin(Int)],
             Union{Missing,Int8}[-128, missing, 127, -128],
             [typemax(Int), typemax(Int) - 1])
    for col in wraps
        lo, hi = TableOps._extent(col)
        @test hi - lo + 1 <= 2 * length(col) + 1024
        @test TableOps._codes_table(col, lo, hi) == TableOps._codes_dict(col)
        @test TableOps._codes(col) == TableOps._codes_dict(col)
    end
    @test ek(wraps[1]; sort = true) == ([2, 1, 2], 2, [2, 1])
    @test ek(wraps[2]; sort = true) == ([1, 2, 1], 2, [1, 2])
    @test ek(wraps[3]; sort = true) == ([1, 3, 2, 1], 3, [1, 3, 2])
    @test ek(wraps[4]; sort = false) == ([1, 2], 2, [1, 2])
    mixed = Union{Int8,UInt64}[Int8(-1), UInt64(5), Int8(-1), UInt64(1), Int8(1)]
    lo, hi = TableOps._extent(mixed)
    @test hi - lo + 1 <= 2 * length(mixed) + 1024
    @test TableOps._codes(mixed) == TableOps._codes_dict(mixed) == ([1, 2, 1, 3, 3], 3)
    # columns that are not a Vector
    @test ek(1:3; sort = true) == ([1, 2, 3], 3, [1, 2, 3])
    @test ek(view([5, 3, 5, 9], 1:3); sort = true) == ([2, 1, 2], 2, [2, 1])
    @test ek(view([5, 3, 5, 9], 2:4), 1:3; sort = false) == ([1, 2, 3], 3, [1, 2, 3])
    @test ek([[0.0], [-0.0]]; sort = false)[2] == 2               # containers: isequal
end

@testset "encode_keys several columns" begin
    @test ek([1, 1, 2, 2, 1], ["x", "y", "x", "x", "x"]; sort = true) ==
        ([1, 2, 3, 3, 1], 3, [1, 2, 3])
    @test ek([2, 1, 2], ["x", "y", "y"]; sort = true) == ([2, 1, 3], 3, [2, 1, 3])
    @test ek([2, 1, 2], ["x", "y", "y"]; sort = false) == ([1, 2, 3], 3, [1, 2, 3])
    @test ek(um(Int)[missing, 1, missing], [1, 1, 1]; sort = true) == ([2, 1, 2], 2, [2, 1])
    @test ek([1, 2, 1], [0.0, -0.0, 0.0]; sort = false) == ([1, 2, 1], 2, [1, 2])
    @test ek([1, 1], [0.0, -0.0]; sort = false) == ([1, 1], 1, [1])   # -0.0 is 0.0
    @test ek(Int[], String[]; sort = true) == (Int[], 0, Int[])
    @test ek([1, 2, 1], ["a", "b", "a"], [true, true, true]; sort = true) ==
        ([1, 2, 1], 2, [1, 2])
    # a code space too large for one Int uses code pairs
    @test TableOps._merge([1, 2, 1], typemax(Int) ÷ 2, [1, 1, 2], 3) == ([1, 2, 3], 3)
    @test TableOps._merge([1, 2, 1], 2, [1, 1, 2], 2) == ([1, 2, 3], 3)
    @test TableOps._merge([2, 1, 2], 2, [1, 1, 1], 1) == ([1, 2, 1], 2)
    # a range too wide for a table but not overflowing: Dict
    @test TableOps._merge([1, 2, 1], 10^6, [1, 1, 2], 10^6) == ([1, 2, 3], 3)
    rng = StableRNG(8); n = 1000
    c1 = [Base.rand(rng, 1:700) for _ in 1:n]
    c2 = [Base.rand(rng, 1:700) for _ in 1:n]
    d = Dict{Tuple{Int,Int},Int}()
    ref = [get!(d, (c1[i], c2[i]), length(d) + 1) for i in 1:n]
    @test ek(c1, c2; sort = false)[1:2] == (ref, length(d))
    @test TableOps._merge(c1, 700, c2, 700) == (ref, length(d))
end

@testset "encode_keys on random tables" begin
    rng = StableRNG(3); n = 1000
    pool = um(Float64)[-0.0, 0.0, 1.5, NaN, Inf, -Inf, missing]
    cols = Dict(:small => [Base.rand(rng, 1:6) for _ in 1:n],
                :wide => [Base.rand(rng, (-10^12, 0, 10^12, 5)) for _ in 1:n],
                :f => [pool[Base.rand(rng, 1:7)] for _ in 1:n],
                :s => [["b", "a", "B", ""][Base.rand(rng, 1:4)] for _ in 1:n],
                :ms => um(String)[Base.rand(rng) < 0.3 ? missing :
                                  string(Base.rand(rng, 1:5)) for _ in 1:n])
    nz(x) = x isa AbstractFloat && x == 0 ? zero(x) : x
    for ks in ([:small], [:wide], [:f], [:s], [:ms], [:small, :s], [:f, :ms, :small],
               [:wide, :f], [:s, :ms, :f, :small])
        cs = AbstractVector[cols[k] for k in ks]
        key(i) = Tuple(nz(c[i]) for c in cs)
        d = Dict{Any,Int}(); firsts = Int[]                  # reference: first appearance
        ref = [get!(() -> (push!(firsts, i); length(firsts)), d, key(i)) for i in 1:n]
        got = TableOps.encode_keys(cs; sort = false)
        @test got == (ref, length(firsts), firsts)
        order = sortperm(firsts; by = i -> key(i), lt = isless)
        rank = invperm(order)
        got = TableOps.encode_keys(cs; sort = true)
        @test got == ([rank[c] for c in ref], length(firsts), firsts[order])
    end
    for T in (Int, Float64, String, um(Int))
        col = T === Int ? cols[:small] : T === Float64 ? Float64.(cols[:small]) :
              T === String ? cols[:s] :
              um(Int)[Base.rand(rng) < 0.2 ? missing : x for x in cols[:small]]
        @test @inferred(TableOps._codes(col)) isa Tuple{Vector{Int},Int}
    end
    two = AbstractVector[[2, 1], ["b", "a"]]
    @test @inferred(TableOps.encode_keys(two; sort = true)) == ([2, 1], 2, [2, 1])
    @test @inferred(TableOps.encode_keys(AbstractVector[[2, 1]]; sort = false)) ==
        ([1, 2], 2, [1, 2])
    @test @inferred(TableOps._codes_dict([2, 1, 2])) == ([1, 2, 1], 2)
    @test @inferred(TableOps._codes_table([5, 3, 5, 9], 3, 9)) == ([1, 2, 1, 3], 3)
    @test @inferred(TableOps._merge([1, 2, 1], 2, [1, 1, 2], 2)) == ([1, 2, 3], 3)
    @test @inferred(TableOps._dense([2, 1, 2], 2)) == ([1, 2, 1], 2)
    sg = TableOps._sortgroups(AbstractVector[[3, 1, 2]], [1, 2, 3], 3, [1, 2, 3])
    @test sg == ([3, 1, 2], 3, [2, 3, 1])
    @test @inferred(TableOps._sortgroups(AbstractVector[[3, 1, 2]], [1, 2, 3], 3,
                                         [1, 2, 3])) isa typeof(sg)
end

@testset "_hasorder" begin
    @test TableOps._hasorder([1, 2]) && TableOps._hasorder(["a"])
    @test TableOps._hasorder(Union{Missing,Float64}[1.0, missing])
    @test TableOps._hasorder(Union{}[])
    @test !TableOps._hasorder(Any[1, 2])
    @test !TableOps._hasorder(ComplexF64[1.0 + 0im])
end

t = Table(; store = ["B", "A", "B", "A", "C"], v = [1, 2, 3, 4, 5],
            flag = [true, false, true, true, false])
u = Table(; var"unit price" = [1.5, 2.5, 1.5], 名前 = ["x", "y", "x"])
c = Table(; c = [1 + 2im, 3 + 4im, 1 + 2im])

@testset "group_by" begin
    gt = group_by(t, :store)
    @test gt isa GroupedTable && gf(gt, :parent) === t && gf(gt, :keys) == [:store]
    ix = gf(gt, :index)
    @test gf(ix, :codes) == [2, 1, 2, 1, 3] && gf(ix, :perm) == [2, 4, 1, 3, 5]
    @test gf(ix, :starts) == [1, 3, 5, 6] && gf(ix, :ngroups) == 3
    ix = gf(group_by(t, :store; sort = false), :index)           # B, A, C
    @test gf(ix, :codes) == [1, 2, 1, 2, 3] && gf(ix, :perm) == [1, 3, 2, 4, 5]
    g2 = group_by(t, :store, :flag)          # (A,false) (A,true) (B,true) (C,false)
    ix = gf(g2, :index)
    @test gf(ix, :codes) == [3, 1, 3, 2, 4] && gf(ix, :perm) == [2, 4, 1, 3, 5]
    @test gf(ix, :starts) == [1, 2, 3, 5, 6] && gf(g2, :keys) == [:store, :flag]
    # pickers, strings, repeats, vectors, pick order
    @test gf(group_by(t, startswith("s")), :keys) == [:store]
    @test gf(group_by(t, "store", "flag"), :keys) == [:store, :flag]
    @test gf(group_by(t, :store, :store), :keys) == [:store]
    @test gf(group_by(t, [:flag, :store]), :keys) == [:flag, :store]
    @test gf(group_by(t, everything()), :keys) == [:store, :v, :flag]
    @test gf(group_by(t, except(:v)), :keys) == [:store, :flag]
    # group_by on a grouped table replaces the grouping
    r = group_by(gt, :flag)
    @test gf(r, :keys) == [:flag] && gf(r, :parent) === t
    @test same_table(r, group_by(t, :flag))
    # missing last; -0.0 one group; NaN one group
    m = Table(; k = um(Int)[2, missing, 1, missing])
    @test gf(gf(group_by(m, :k), :index), :codes) == [2, 3, 1, 3]
    z = Table(; k = [0.0, -0.0, NaN, NaN, 1.0])
    @test gf(gf(group_by(z, :k), :index), :ngroups) == 3
    @test gf(gf(group_by(z, :k), :index), :codes) == [1, 1, 3, 3, 2]
    # no rows, one row, all missing, names
    z0 = group_by(Table(; a = Int[], s = String[]), :a)
    @test gf(gf(z0, :index), :ngroups) == 0 && gf(gf(z0, :index), :starts) == [1]
    @test gf(gf(group_by(Table(; a = [1]), :a), :index), :ngroups) == 1
    @test gf(gf(group_by(Table(; a = [missing, missing]), :a), :index), :ngroups) == 1
    @test gf(group_by(u, Symbol("unit price"), "名前"), :keys) ==
        [Symbol("unit price"), :名前]
    kc = Table(; keys = [1, 1, 2], parent = ["a", "b", "c"])  # field names as columns
    @test group_by(kc, :keys).keys == [1, 1, 2] &&
        group_by(kc, :keys).parent == ["a", "b", "c"]
    # unsortable keys: fine for sort = false
    @test gf(gf(group_by(c, :c; sort = false), :index), :ngroups) == 2
    # forms, input unchanged, foreign input
    @test same_table(check_forms_agree(group_by, t, :store), group_by(t, :store))
    check_input_unchanged(x -> group_by(x, :store), t)
    @test same_table(t |> group_by(:store), group_by(t, :store))
    @test same_table(gt |> group_by(:flag), group_by(t, :flag))
    @test gf(group_by((a = [1, 1, 2],), :a), :parent) isa Table
    src = [1, 1, 2]
    fg = group_by((a = src,), :a)
    @test getfield(gf(fg, :parent), :columns)[1] === src
    pg = (a = src,) |> group_by(:a)
    @test getfield(gf(pg, :parent), :columns)[1] === src
    @test same_table(pg, fg)
    pf = t |> group_by(:store; sort = false)
    @test same_table(pf, group_by(t, :store; sort = false))
    @test gf(gf(pf, :index), :codes) == [1, 2, 1, 2, 3]
    # errors
    @test msg(() -> group_by(t)) ==
        "group_by: no columns picked. Got an empty selection. Name at least one " *
        "column, for example group_by(t, :a); to summarize the whole table leave " *
        "out group_by."
    @test msg(() -> group_by(t, startswith("zz"))) == msg(() -> group_by(t))
    @test msg(() -> group_by()) == msg(() -> group_by(t))
    @test msg(() -> group_by(t, :zz)) ==
        "group_by: column not found. Got :zz. Available columns: :store, :v, :flag."
    @test msg(() -> group_by(5)) ==
        "group_by: the first argument is neither a table nor a column picker. " *
        "Got 5. Pass a table, or pickers such as group_by(:a, :b) for the pipe form."
    @test msg(() -> group_by(:store)(5)) ==
        "group_by: input is not a Tables.jl table. Got Int64. Pass a NamedTuple of " *
        "vectors, a vector of NamedTuples or another Tables.jl table; collect a " *
        "generator first: Table(collect(x))."
    @test msg(() -> group_by(t, :store; sort = 1)) ==
        "group_by: sort must be true or false. Got 1. Write sort = true or sort = false."
    @test msg(() -> group_by(:store; sort = 1)) ==
        msg(() -> group_by(t, :store; sort = 1))
    @test msg(() -> group_by(; sort = 1)) == msg(() -> group_by(t, :store; sort = 1))
    @test msg(() -> group_by(t, :store => sum)) ==
        "group_by: not a column picker. Got :store => sum. Use a name, a vector " *
        "of names, a predicate such as startswith(\"a\") or contains(r\"^q\"), " *
        "everything(), of_type(T) or except(...)."
    noorder(n, T) = "group_by: a group key has no order. Got $n with element type " *
        "$T. Groups are sorted by key, and isless cannot compare these values; use " *
        "sort = false for the order of first appearance, or convert the column first."
    @test msg(() -> group_by(c, :c)) == noorder("c", "Complex{Int64}")
    @test msg(() -> group_by(Table(; m = Any[1, "a"]), :m)) == noorder("m", "Any")
    @test msg(() -> group_by(Table(), :a)) ==
        "group_by: column not found. Got :a. The table has no columns."
    @test msg(() -> group_by(Table(), everything())) == msg(() -> group_by(t))
end

@testset "GroupedTable behaves as a table" begin
    gt = group_by(t, :store)
    @test ungroup(gt) === t && ungroup(t) === t && (gt |> ungroup) === t
    @test ungroup()(gt) === t && as_table(gt) === t
    @test ungroup((a = [1],)) isa Table
    @test nrow(gt) == 5 && ncol(gt) == 3 && names(gt) == [:store, :v, :flag]
    @test gt.v == [1, 2, 3, 4, 5] && propertynames(gt) == (:store, :v, :flag)
    @test msg(() -> gt.zz) ==
        "getproperty: column not found. Got :zz. Available columns: :store, :v, :flag."
    @test msg(() -> ungroup(5)) ==
        "ungroup: input is not a Tables.jl table. Got Int64. Pass a NamedTuple of " *
        "vectors, a vector of NamedTuples or another Tables.jl table; collect a " *
        "generator first: Table(collect(x))."
    @test Tables.istable(gt) && Tables.columnaccess(typeof(gt))
    @test Tables.columntable(gt) == Tables.columntable(t)
    @test isequal(Table(gt), t) && Tables.schema(gt) == Tables.schema(t)
    @test Tables.getcolumn(gt, 2) === t.v && Tables.getcolumn(gt, :v) === t.v
    @test Tables.columnnames(gt) == Tables.columnnames(t) == [:store, :v, :flag]
    @test Tables.schema(gt).names == (:store, :v, :flag)
    @test Tables.schema(gt).types == (String, Int64, Bool)
    plain(x; size = (24, 80)) = (b = IOBuffer();
        show(IOContext(b, :displaysize => size, :limit => true), MIME"text/plain"(), x);
        String(take!(b)))
    a = group_by(Table(; a = [1, 1, 2]), :a)
    @test plain(a) ==
        "GroupedTable: 2 groups by a\n3×1 Table\n     a\n Int64\n ─────\n" *
        "     1\n     1\n     2"
    @test sprint(show, a) == "GroupedTable: 2 groups by a"
    @test sprint(show, group_by(Table(; a = [1]), :a)) == "GroupedTable: 1 group by a"
    @test sprint(show, group_by(Table(; a = Int[]), :a)) == "GroupedTable: 0 groups by a"
    @test sprint(show, group_by(t, :store, :flag)) ==
        "GroupedTable: 4 groups by store, flag"
    @test startswith(plain(group_by(u, Symbol("unit price"))),
        "GroupedTable: 2 groups by unit price")
    io = IOBuffer(); glimpse(io, a)
    @test String(take!(io)) ==
        "GroupedTable: 2 groups by a\n3×1 Table\n a  Int64  1, 1, 2\n"
    check_grouped_input_unchanged(g -> (nrow(g); plain(g); g.v), gt)
    @test TableOps._grouplabel(gt, 1) == "store = \"A\""
    @test TableOps._grouplabel(group_by(t, :store, :flag), 3) ==
        "store = \"B\", flag = true"
    @test TableOps._grouplabel(group_by(u, Symbol("unit price")), 2) ==
        "var\"unit price\" = 2.5"
    @test @inferred(TableOps._grouplabel(gt, 1)) isa String
    mk = group_by(Table(; k = um(Int)[1, missing, 1]), :k)
    @test TableOps._grouplabel(mk, 2) == "k = missing"
    en = group_by(Table(; (Symbol("a\nb") => [1, 1],)...), Symbol("a\nb"))
    @test sprint(show, en) == "GroupedTable: 1 group by a\\nb"
    @test TableOps._grouplabel(en, 1) == "var\"a\nb\" = 1"
    lk = Symbol("a_very_long_key_name_that_is_cut")
    @test sprint(show, group_by(Table(; (lk => [1, 1],)...), lk)) ==
        "GroupedTable: 1 group by a_very_long_key_nam…"
end

@testset "column verbs on a grouped table" begin
    gt = group_by(t, :store)
    ix = gf(gt, :index)
    keep = "select: a group column would be removed. Got :store. " *
        "Keep it among the picks, or call ungroup first."
    r = select(gt, :store, :v)
    @test r isa GroupedTable && gf(r, :keys) == [:store] && gf(r, :index) === ix
    @test names(r) == [:store, :v] && gf(gf(r, :parent), :columns)[2] === gf(t, :columns)[2]
    @test names(select(gt, :v, :store)) == [:v, :store]
    @test names(select(gt, :store; w = :v)) == [:store, :w]
    @test names(select(gt, everything())) == [:store, :v, :flag]
    @test msg(() -> select(gt, :v)) == keep
    @test gf(select(gt, :v; s = :store), :keys) == [:s]
    @test gf(select(gt, :v; s = :store, store = :v), :keys) == [:s]
    g2 = group_by(t, :store, :flag)
    @test gf(select(g2, :v; flag = :store, store = :flag), :keys) == [:flag, :store]
    @test msg(() -> select(group_by(t, :store, :flag), :v, :flag)) == keep
    @test msg(() -> select(gt, :zz)) ==
        "select: column not found. Got :zz. Available columns: :store, :v, :flag."
    r = rename(gt; s = :store)
    @test gf(r, :keys) == [:s] && names(r) == [:s, :v, :flag] && gf(r, :index) === ix
    @test gf(rename(gt; w = :v), :keys) == [:store]
    @test gf(rename(group_by(t, :store, :flag); f = :flag, st = :store), :keys) ==
        [:st, :f]
    @test gf(rename(gt; store = :store), :keys) == [:store]
    @test gf(rename(gt; store = :v, v = :store), :keys) == [:v]
    @test msg(() -> rename(gt; v = :store)) == msg(() -> rename(t; v = :store))
    @test msg(() -> rename(gt; a = :store, b = :store)) ==
        msg(() -> rename(t; a = :store, b = :store))
    r = relocate(gt, :v)
    @test names(r) == [:v, :store, :flag] && gf(r, :keys) == [:store]
    @test gf(r, :index) === ix
    @test names(relocate(gt, :store; after = :flag)) == [:v, :flag, :store]
    @test msg(() -> relocate(gt, :v; before = :zz)) ==
        msg(() -> relocate(t, :v; before = :zz))
    @test pull(gt, :v) == [1, 2, 3, 4, 5] && pull(gt, "store") === gf(t, :columns)[1]
    @test msg(() -> pull(gt, :zz)) == msg(() -> pull(t, :zz))
    @test same_table(check_forms_agree(select, gt, :store, :v), select(gt, :store, :v))
    @test same_table(check_forms_agree(rename, gt; s = :store), rename(gt; s = :store))
    @test same_table(check_forms_agree(relocate, gt, :v), relocate(gt, :v))
    @test pull(:v)(gt) == pull(gt, :v)
    check_grouped_input_unchanged(
        g -> (select(g, :store); rename(g; s = :store); relocate(g, :v); pull(g, :v)),
        gt)
    # a key renamed in select follows the rename
    r = select(gt, s = :store)
    @test r isa GroupedTable && gf(r, :keys) == [:s] && gf(r, :index) === ix
    @test names(r) == [:s] && gf(gf(r, :parent), :columns)[1] === gf(t, :columns)[1]
    r = select(gt, :store; s = :store)
    @test gf(r, :keys) == [:store] && names(r) == [:store, :s] && gf(r, :index) === ix
    @test gf(select(gt, s = "store"), :keys) == [:s]
    @test gf(select(gt, :v; s = :store, w = :store), :keys) == [:s]
    @test gf(select(gt, :v; w = :store, s = :store), :keys) == [:w]
    @test msg(() -> select(gt, :v; store = :v)) == keep
    @test msg(() -> select(gt, :flag; store = :flag)) == keep
    g2 = group_by(t, :store, :flag)
    r = select(g2, :flag, :v; s = :store)
    @test gf(r, :keys) == [:s, :flag] && names(r) == [:flag, :v, :s]
    @test gf(r, :index) === gf(g2, :index)
    @test same_table(check_forms_agree(select, gt, :v; s = :store),
        select(gt, :v; s = :store))
    @test same_table(gt |> select(s = :store), select(gt, s = :store))
    @test msg(() -> (gt |> select(:v; store = :v))) == keep
    # a key renamed from a String; columns are shared
    r = rename(gt; s = "store")
    @test gf(r, :keys) == [:s] && gf(r, :index) === ix
    r = rename(gt; s = :store)
    @test all(i -> gf(gf(r, :parent), :columns)[i] === gf(t, :columns)[i], 1:3)
    r = relocate(gt, :v)
    @test all(n -> pull(r, n) === pull(t, n), names(t))
    @test msg(() -> pull(gt, 1)) == msg(() -> pull(t, 1))
    # wrong types give the messages of the plain table
    @test msg(() -> rename(gt; s = 5)) == msg(() -> rename(t; s = 5))
    @test msg(() -> rename(gt, :a => :b)) == msg(() -> rename(t, :a => :b))
    @test msg(() -> select(gt, 5)) == msg(() -> select(t, 5))
    @test msg(() -> select(gt)) == msg(() -> select(t))
    # a key with missing, and one row
    mk = Table(; k = um(Int)[2, missing, 1], x = [1, 2, 3])
    gm = group_by(mk, :k)
    mi = gf(gm, :index)
    @test gf(select(gm, :k), :index) === mi && gf(select(gm, :k), :keys) == [:k]
    @test gf(rename(gm; j = :k), :keys) == [:j] && gf(rename(gm; j = :k), :index) === mi
    @test gf(relocate(gm, :x), :keys) == [:k] && gf(relocate(gm, :x), :index) === mi
    @test gf(select(gm, j = :k), :keys) == [:j]
    @test msg(() -> select(gm, :x)) ==
        "select: a group column would be removed. Got :k. " *
        "Keep it among the picks, or call ungroup first."
    g1 = group_by(Table(; a = [1], b = [2]), :a)
    @test gf(gf(select(g1, :a), :index), :ngroups) == 1
    @test gf(rename(g1; z = :a), :keys) == [:z]
    @test gf(relocate(g1, :b), :keys) == [:a]
    z0 = group_by(Table(; a = Int[], s = String[]), :a)
    @test gf(gf(select(z0, :a), :index), :ngroups) == 0
    @test gf(rename(z0; b = :a), :keys) == [:b]
    q = group_by(u, Symbol("unit price"))
    @test gf(rename(q; k = Symbol("unit price")), :keys) == [:k]
    @test gf(rename(rename(q; k = Symbol("unit price")); var"unit price" = :k), :keys) ==
        [Symbol("unit price")]
    @test gf(select(q, "unit price"), :keys) == [Symbol("unit price")]
    # no renames keeps the keys and the index
    @test gf(rename(gt), :keys) == [:store] && gf(rename(gt), :index) === ix
    @test names(rename(gt)) == names(t)
    # a Unicode key renamed in select follows the rename
    n = group_by(u, :名前)
    r = select(n, k = :名前)
    @test gf(r, :keys) == [:k] && gf(r, :index) === gf(n, :index) && names(r) == [:k]
    r = select(n, Symbol("unit price"); 名 = :名前)
    @test gf(r, :keys) == [:名] && names(r) == [Symbol("unit price"), :名]
    @test msg(() -> select(n, Symbol("unit price"))) ==
        "select: a group column would be removed. Got :名前. " *
        "Keep it among the picks, or call ungroup first."
    # the keys vector is shared, never copied or changed
    @test gf(relocate(gt, :v), :keys) === gf(gt, :keys)
end

tg = Table(; g = ["b", "a", "b", "a", "b"], x = [1, 2, 3, 4, 5])
gx = group_by(tg, :g)

@testset "grouped mutate" begin
    r = mutate(gx; cs = :x => cumsum)
    @test r isa GroupedTable && getproperty(r, :cs) == [1, 2, 4, 6, 9]
    @test eltype(r.cs) == Int && names(r) == [:g, :x, :cs]
    @test gf(r, :index) === gf(gx, :index) && gf(r, :keys) == [:g]
    @test gf(r, :keys) === gf(gx, :keys)
    @test gf(gf(r, :parent), :columns)[2] === gf(tg, :columns)[2]
    @test mutate(gx; d = :x => (x -> x .- sum(x))).d == [-8, -4, -6, -2, -4]
    @test mutate(gx; m = :x => sum).m == [9, 6, 9, 6, 9]
    @test mutate(gx; m = :x => maximum).m == [5, 4, 5, 4, 5]
    @test mutate(gx; k = t -> nrow(t)).k == [3, 2, 3, 2, 3]
    @test mutate(gx; k = t -> t.x[1]).k == [1, 2, 1, 2, 1]
    @test mutate(gx; r = "EU").r == fill("EU", 5) && mutate(gx; c = 7).c == fill(7, 5)
    @test eltype(mutate(gx; r = "EU").r) == String && eltype(mutate(gx; c = 7).c) == Int
    @test mutate(gx; y = :x).y == tg.x
    @test gf(gf(mutate(gx; y = :x), :parent), :columns)[3] !== tg.x
    @test mutate(gx; s = :x => sum, e = [:x, :s] => (x, s) -> x .- s).e ==
        [-8, -4, -6, -2, -4]
    @test mutate(gx; x = :x => (x -> x .* 2)).x == [2, 4, 6, 8, 10]
    @test names(mutate(gx; x = :x => (x -> x .* 2))) == [:g, :x]
    @test mutate(gx; w = :x => (x -> Any[v for v in x])).w isa Vector{Int}
    zm = mutate(gx; z = :x => (x -> sum(x) > 6 ? x : fill(missing, length(x))))
    @test isequal(zm.z, [1, missing, 3, missing, 5]) && eltype(zm.z) == Union{Missing,Int}
    @test mutate(gx; z = :x => (x -> sum(x) > 100 ? x : fill(missing, length(x)))).z isa
        Vector{Missing}
    @test mutate(gx) === gx
    # the group order is not the table order
    gu0 = group_by(tg, :g; sort = false)
    @test mutate(gu0; cs = :x => cumsum).cs == [1, 2, 4, 6, 9]
    @test mutate(gu0; f = :x => first).f == [1, 2, 1, 2, 1]
    @test mutate(gx; f = :x => first).f == [1, 2, 1, 2, 1]
    @test mutate(gx; r = :x => (x -> reverse(x))).r == [5, 4, 3, 2, 1]
    # a result of length 1 is repeated for the group
    @test mutate(gx; s = :x => (x -> [sum(x)])).s == [9, 6, 9, 6, 9]
    @test mutate(gx; s = :x => (x -> (sum(x) > 6 ? [0] : x))).s == [0, 2, 0, 4, 0]
    # missing keys and later specs
    gm = group_by(Table(; k = um(Int)[1, missing, 1, missing], v = [10, 20, 30, 40]), :k)
    @test mutate(gm; c = :v => cumsum).c == [10, 20, 40, 60]
    # NaN key and NaN values
    gn = group_by(Table(; k = [NaN, 1.0, NaN], v = [1.0, NaN, 3.0]), :k)
    @test mutate(gn; c = :v => cumsum).c[[1, 3]] == [1.0, 4.0]
    @test isnan(mutate(gn; c = :v => cumsum).c[2])
    # an all-missing column and a missing value
    am = Table(; k = [1, 1, 2], v = fill(missing, 3), w = um(Int)[1, missing, 3])
    ga = group_by(am, :k)
    @test mutate(ga; z = :v => (x -> x)).z isa Vector{Missing}
    @test isequal(mutate(ga; z = :w => (x -> x)).z, [1, missing, 3])
    @test eltype(mutate(ga; z = :w => (x -> x)).z) == Union{Missing,Int}
    @test isequal(mutate(ga; z = :w => (x -> [coalesce(x[1], 0)])).z, [1, 1, 3])
    @test eltype(mutate(ga; z = :w => (x -> [coalesce(x[1], 0)])).z) == Int
    # two keys
    g2 = group_by(t, :store, :flag)
    @test mutate(g2; c = :v => cumsum).c == [1, 2, 4, 4, 5]
    @test msg(() -> mutate(g2; store = 1)) ==
        "mutate: a group column cannot be changed. Got :store. Changing it would move " *
        "rows between groups; call ungroup first, and group_by again afterwards."
    @test msg(() -> mutate(g2; z = 1, flag = 1)) ==
        "mutate: a group column cannot be changed. Got :flag. Changing it would move " *
        "rows between groups; call ungroup first, and group_by again afterwards."
    # one group, one row, no rows, no columns
    @test mutate(group_by(Table(; a = [1, 1], v = [1, 2]), :a); c = :v => cumsum).c ==
        [1, 3]
    @test mutate(group_by(Table(; a = [1], v = [5]), :a); c = :v => cumsum).c == [5]
    @test mutate(group_by(Table(; a = [1], v = [5]), :a); c = 7).c == [7]
    # no groups: acts as an ungrouped empty table
    ze = Table(; a = Int[], v = Int[])
    gz = group_by(ze, :a)
    z0 = mutate(gz; c = :v => cumsum)
    @test z0 isa GroupedTable && nrow(z0) == 0 && eltype(z0.c) == Int
    @test gf(z0, :keys) === gf(gz, :keys) && gf(z0, :index) === gf(gz, :index)
    @test eltype(mutate(gz; v = :v => cumsum).v) == Int
    @test eltype(mutate(gz; y = :v).y) == Int && mutate(gz; y = :v).y !== ze.v
    @test mutate(ze; y = :v).y !== ze.v    # 1.12: mightalias(v, v) is false when empty
    @test eltype(mutate(gz; c = 7).c) == Int
    @test eltype(mutate(gz; c = "x").c) == String
    @test eltype(mutate(gz; c = missing).c) == Missing
    @test eltype(mutate(gz; k = t -> t.v).k) == Int
    @test eltype(mutate(gz; k = t -> nrow(t)).k) == Int
    for kw in ((c = :v => cumsum,), (v = :v => cumsum,), (y = :v,), (c = 7,),
               (k = t -> t.v,), (k = [1],), (c = :v => (x -> [1]),),
               (c = :v => (x -> [missing]),), (c = :v => (x -> Any[]),))
        @test same_table(ungroup(mutate(gz; kw...)), mutate(ze; kw...))
    end
    ncalls = Ref(0)
    mutate(gz; c = :v => (x -> (ncalls[] += 1; x)))
    @test ncalls[] == 1
    function exc(f)
        try
            f()
        catch e
            (typeof(e), e isa ArgumentError ? e.msg : nothing)
        end
    end
    @test exc(() -> mutate(gz; m = :v => maximum)) isa Tuple
    @test exc(() -> mutate(gz; m = :v => maximum)) ==
        exc(() -> mutate(ze; m = :v => maximum))
    @test msg(() -> mutate(ze; c = :zz => sum)) !== nothing
    @test msg(() -> mutate(gz; c = :zz => sum)) == msg(() -> mutate(ze; c = :zz => sum))
    @test msg(() -> mutate(gz; a = 1)) ==
        "mutate: a group column cannot be changed. Got :a. Changing it would move rows " *
        "between groups; call ungroup first, and group_by again afterwards."
    @test msg(() -> mutate(ze; c = :v => (x -> (1, 2)))) !== nothing
    @test msg(() -> mutate(gz; c = :v => (x -> (1, 2)))) ==
        msg(() -> mutate(ze; c = :v => (x -> (1, 2))))
    @test msg(() -> mutate(Table(; a = Int[]); c = :zz => sum)) !== nothing
    @test msg(() -> mutate(group_by(Table(; a = Int[]), :a); c = :zz => sum)) ==
        msg(() -> mutate(Table(; a = Int[]); c = :zz => sum))
    gk = group_by(Table(; a = [1, 1]), :a)
    @test names(mutate(gk; b = :a => cumsum)) == [:a, :b]
    # Unicode and spaced names
    gu = group_by(Table(; 組 = ["a", "b", "a"], var"unit price" = [1, 2, 3]), :組)
    @test mutate(gu; cum = Symbol("unit price") => cumsum).cum == [1, 2, 4]
    @test mutate(gu; var"new col" = Symbol("unit price") => cumsum).var"new col" ==
        [1, 2, 4]
    @test msg(() -> mutate(gu; 組 = 1)) ==
        "mutate: a group column cannot be changed. Got :組. Changing it would move " *
        "rows between groups; call ungroup first, and group_by again afterwards."
    # a function of the group sees all columns, as views
    seen = Ref{Any}(nothing)
    mutate(gx; z = t -> (seen[] = t; 1))
    @test seen[] isa Table && names(seen[]) == [:g, :x] && seen[].x isa SubArray
    @test mutate(gx; z = t -> sum(t.x)).z == [9, 6, 9, 6, 9]
    @test mutate(gx; d = :x => (x -> x isa SubArray)).d == fill(true, 5)
    # random table against a loop
    rng = StableRNG(8); n = 1000
    d = Table(; g = [Base.rand(rng, 1:20) for _ in 1:n],
                x = [Base.rand(rng, 1:9) for _ in 1:n])
    ref = zeros(Int, n); acc = Dict{Int,Int}()
    for i in 1:n
        ref[i] = acc[d.g[i]] = get(acc, d.g[i], 0) + d.x[i]
    end
    @test mutate(group_by(d, :g); cs = :x => cumsum).cs == ref
    @test mutate(group_by(d, :g; sort = false); cs = :x => cumsum).cs == ref
    tot = Dict{Int,Int}()
    for i in 1:n
        tot[d.g[i]] = get(tot, d.g[i], 0) + d.x[i]
    end
    @test mutate(group_by(d, :g); s = :x => sum).s == [tot[k] for k in d.g]
    cnt = Dict{Int,Int}()
    for k in d.g
        cnt[k] = get(cnt, k, 0) + 1
    end
    @test mutate(group_by(d, :g); k = t -> nrow(t)).k == [cnt[k] for k in d.g]
    @test mutate(group_by(d, :g); s = :x => sum, e = [:x, :s] => (x, s) -> x .- s).e ==
        [d.x[i] - tot[d.g[i]] for i in 1:n]
    # forms, input unchanged, concrete types
    @test same_table(check_forms_agree(mutate, gx; cs = :x => cumsum), r)
    @test same_table(gx |> mutate(cs = :x => cumsum), r)
    check_input_unchanged(x -> mutate(group_by(x, :g), cs = :x => cumsum), tg)
    check_grouped_input_unchanged(g -> mutate(g; cs = :x => cumsum), gx)
    check_grouped_input_unchanged(g -> mutate(g; z = t -> sum(t.x), y = :x), gx)
    check_concrete_eltypes(r)
    check_concrete_eltypes(zm)
    # engine pieces
    gi = gf(gx, :index)
    @test @inferred(TableOps._gsorted(tg, gi, [:x])) isa Table
    @test getfield(TableOps._gsorted(tg, gi, [:x]), :columns)[1] == [2, 4, 1, 3, 5]
    @test getfield(TableOps._gsorted(tg, gi, [:g, :x]), :columns)[1] ==
        ["a", "a", "b", "b", "b"]
    @test names(TableOps._gsorted(tg, gi, Symbol[])) == Symbol[]
    @test @inferred(TableOps._fillparts(Int, Vector[[1], [2, 3]], [1, 2, 4])) == [1, 2, 3]
    fp = @inferred TableOps._fillparts(um(Int), Vector[[1], [missing, 3]], [1, 2, 4])
    @test isequal(fp, [1, missing, 3]) && eltype(fp) == um(Int)
    @test msg(() -> TableOps._gsorted(tg, gi, [:zz])) ==
        "mutate: column not found. Got :zz. Available columns: :g, :x."
    st = TableOps._gsorted(tg, gi, [:g, :x])
    w = @inferred TableOps._window(st, 3, 5)
    @test w isa Table && names(w) == [:g, :x] && w.x == [1, 3, 5] && w.x isa SubArray
    sp(; kw...) = TableOps._specs(:mutate, (), kw)
    @test @inferred(TableOps._needed(sp(a = :x => sum), tg)) == [:x]
    @test TableOps._needed(sp(c = 7), tg) == Symbol[]
    @test TableOps._needed(sp(f = t -> 1), tg) == [:g, :x]
    @test TableOps._needed(sp(a = [:x, :g] => (x, g) -> 1, b = :x, c = :x), tg) ==
        [:x, :g]
    @test TableOps._needed(sp(c = 7, f = t -> 1), tg) == [:g, :x]
    @test TableOps._groupvec(:mutate, :z, [1, 2], 2, nothing) == [1, 2]
    @test TableOps._groupvec(:mutate, :z, 5, 3, nothing) == [5, 5, 5]
    @test TableOps._groupvec(:mutate, :z, [5], 3, (gx, 1)) == [5, 5, 5]
    @test msg(() -> TableOps._groupvec(:mutate, :z, [5, 6], 3, (gx, 2))) ==
        "mutate: a column has the wrong length. Got z has 2 rows, the group g = \"b\" " *
        "has 3. Return a single value (repeated for every row) or exactly 3 values."
    @test TableOps._grplabel(nothing) == ""
    @test TableOps._grplabel((gx, 2)) == "g = \"b\""
    # errors
    @test msg(() -> mutate(gx; g = 1)) ==
        "mutate: a group column cannot be changed. Got :g. Changing it would move rows " *
        "between groups; call ungroup first, and group_by again afterwards."
    @test msg(() -> mutate(gx; z = :x => (x -> sum(x) > 6 ? x : Float64.(x)))) ==
        "mutate: a column mixes element types. Got z holds Float64 in group g = \"a\" " *
        "and Int64 in group g = \"b\". Give the column one element type, for example " *
        "by converting the values."
    @test msg(() -> mutate(gx; z = :x => (x -> sum(x) > 6 ? Float64.(x) : x))) ==
        "mutate: a column mixes element types. Got z holds Int64 in group g = \"a\" " *
        "and Float64 in group g = \"b\". Give the column one element type, for example " *
        "by converting the values."
    zf = mutate(gx; z = :x => (x -> sum(x) > 6 ? fill(missing, length(x)) : Float64.(x)))
    @test isequal(zf.z, [missing, 2.0, missing, 4.0, missing])
    @test eltype(zf.z) == Union{Missing,Float64}
    @test msg(() -> mutate(gx; z = :x => (x -> x[1:2]))) ==
        "mutate: a column has the wrong length. Got z has 2 rows, the group g = \"b\" " *
        "has 3. Return a single value (repeated for every row) or exactly 3 values."
    @test msg(() -> mutate(gx; z = :x => (x -> vcat(x, x)))) ==
        "mutate: a column has the wrong length. Got z has 4 rows, the group g = \"a\" " *
        "has 2. Return a single value (repeated for every row) or exactly 2 values."
    @test msg(() -> mutate(gx; z = [1, 2, 3, 4, 5])) ==
        "mutate: a column has the wrong length. Got z has 5 rows, the group g = \"a\" " *
        "has 2. Return a single value (repeated for every row) or exactly 2 values."
    # a vector value is evaluated per group too
    ge = group_by(Table(; g = ["a", "b", "a", "b"], x = [1, 2, 3, 4]), :g)
    @test mutate(ge; z = [1, 2]).z == [1, 1, 2, 2]
    @test mutate(ge; z = [7]).z == [7, 7, 7, 7]
    # a group column is refused whatever the specification
    g4 = "mutate: a group column cannot be changed. Got :g. Changing it would move rows " *
        "between groups; call ungroup first, and group_by again afterwards."
    @test msg(() -> mutate(gx; g = :x)) == g4
    @test msg(() -> mutate(gx; g = :x => sum)) == g4
    @test msg(() -> mutate(gx; g = t -> 1)) == g4
    @test msg(() -> mutate(gx; z = :x => (x -> Any[x[1], 1.0]))) ==
        "mutate: a column mixes element types. Got z holds Int64 and Float64 in " *
        "group g = \"a\". Give the column one element type, for example by converting " *
        "the values."
    @test mutate(gx; s = :x => sum, e = t -> t.x .- t.s).e == [-8, -4, -6, -2, -4]
    # a later spec sees an overwritten column, per group
    @test mutate(gx; x = :x => (x -> x .* 2), y = :x => cumsum).y == [2, 4, 8, 12, 18]
    # a function that changes its view does not change the table
    zz = check_grouped_input_unchanged(
        g -> mutate(g; y = :x => (x -> (x .= 0; sum(x)))), gx)
    @test zz.y == fill(0, 5) && zz.x == [1, 2, 3, 4, 5]
    zt = check_grouped_input_unchanged(
        g -> mutate(g; y = t -> (t.x .= 0; length(t.x))), gx)
    @test zt.y == [3, 2, 3, 2, 3] && tg.x == [1, 2, 3, 4, 5]
    # an earlier group with only missing does not hide a mix
    gq = group_by(Table(; g = ["a", "b", "c"], x = [1, 2, 3]), :g)
    @test msg(() -> mutate(gq; z = :x => (x -> x[1] == 1 ? [missing] :
        x[1] == 2 ? [1.0] : [1]))) ==
        "mutate: a column mixes element types. Got z holds Float64 in group g = \"b\" " *
        "and Int64 in group g = \"c\". Give the column one element type, for example " *
        "by converting the values."
    # sort = false, a function of the table, a missing key
    gk0 = group_by(Table(; k = um(Int)[missing, 1, missing, 1], v = [1, 2, 3, 4]), :k;
                   sort = false)
    @test mutate(gk0; n = t -> sum(t.v)).n == [4, 6, 4, 6]
    @test mutate(gk0; c = t -> cumsum(t.v)).c == [1, 2, 4, 6]
    @test msg(() -> mutate(gk0; z = t -> t.v[1:0])) ==
        "mutate: a column has the wrong length. Got z has 0 rows, the group k = missing " *
        "has 2. Return a single value (repeated for every row) or exactly 2 values."
    @test msg(() -> mutate(gm; z = :v => (x -> x[1:0]))) ==
        "mutate: a column has the wrong length. Got z has 0 rows, the group k = 1 " *
        "has 2. Return a single value (repeated for every row) or exactly 2 values."
    gmm = group_by(Table(; k = um(Int)[1, missing, missing], v = [1, 2, 3]), :k)
    @test msg(() -> mutate(gmm; z = :v => (x -> x[1] == 1 ? x : x[1:0]))) ==
        "mutate: a column has the wrong length. Got z has 0 rows, the group k = missing " *
        "has 2. Return a single value (repeated for every row) or exactly 2 values."
    @test msg(() -> mutate(g2; z = :v => (x -> x[1:0]))) ==
        "mutate: a column has the wrong length. Got z has 0 rows, the group " *
        "store = \"A\", flag = false has 1. Return a single value (repeated for every " *
        "row) or exactly 1 values."
    @test msg(() -> mutate(gx; z = :x => (x -> nothing))) ==
        "mutate: a function returned nothing for z. Got nothing. Return a value; " *
        "use missing for an absent one."
    @test msg(() -> mutate(tg, :x => sum)) !== nothing
    @test msg(() -> mutate(gx, :x => sum)) == msg(() -> mutate(tg, :x => sum))
    @test msg(() -> mutate(tg; z = :zz => sum)) !== nothing
    @test msg(() -> mutate(gx; z = :zz => sum)) == msg(() -> mutate(tg; z = :zz => sum))
    @test msg(() -> mutate(tg; z = (1, 2))) !== nothing
    @test msg(() -> mutate(gx; z = (1, 2))) == msg(() -> mutate(tg; z = (1, 2)))
    @test msg(() -> mutate(tg; z = :x => (x -> (1, 2)))) !== nothing
    @test msg(() -> mutate(gx; z = :x => (x -> (1, 2)))) ==
        msg(() -> mutate(tg; z = :x => (x -> (1, 2))))
    @test msg(() -> mutate(tg, 5)) !== nothing
    @test msg(() -> mutate(gx, 5)) == msg(() -> mutate(tg, 5))
    @test msg(() -> mutate(tg; z = :x => 5)) !== nothing
    @test msg(() -> mutate(gx; z = :x => 5)) == msg(() -> mutate(tg; z = :x => 5))
    # the ungrouped length message does not change
    @test msg(() -> mutate(tg; z = [1, 2])) ==
        "mutate: a column has the wrong length. Got z has 2 rows, the table has 5. " *
        "Return a single value (repeated for every row) or exactly 5 values."
end

# The index a fresh group_by would give for the same rows.
function freshindex(r, sort)
    ix = getfield(group_by(getfield(r, :parent), getfield(r, :keys)...; sort), :index)
    map(f -> getfield(ix, f), (:codes, :perm, :starts, :ngroups))
end
resindex(r) = map(f -> getfield(getfield(r, :index), f), (:codes, :perm, :starts, :ngroups))

@testset "_regroup" begin
    ix(r, f) = getfield(getfield(r, :index), f)
    r = TableOps._regroup(gx, TableOps._take(tg, [3, 4, 5]), [3, 4, 5])
    @test ix(r, :codes) == [2, 1, 2] && ix(r, :perm) == [2, 1, 3]
    @test ix(r, :starts) == [1, 2, 4] && ix(r, :ngroups) == 2
    r = TableOps._regroup(gx, TableOps._take(tg, [2, 4]), [2, 4])       # b disappears
    @test ix(r, :codes) == [1, 1] && ix(r, :ngroups) == 1 && ix(r, :starts) == [1, 3]
    r = TableOps._regroup(gx, TableOps._take(tg, [1, 3]), [1, 3])       # a disappears
    @test ix(r, :codes) == [1, 1] && ix(r, :ngroups) == 1 && ix(r, :perm) == [1, 2]
    r = TableOps._regroup(gx, TableOps._take(tg, Int[]), Int[])
    @test ix(r, :ngroups) == 0 && ix(r, :starts) == [1] && ix(r, :codes) == Int[]
    r = TableOps._regroup(gx, TableOps._take(tg, [5, 1]), [5, 1])
    @test gf(r, :keys) == [:g] && ix(r, :codes) == [1, 1] && ix(r, :perm) == [1, 2]
    r = TableOps._regroup(gx, TableOps._take(tg, [2, 1]), [2, 1])       # keeps group order
    @test ix(r, :codes) == [1, 2] && ix(r, :starts) == [1, 2, 3]
    r = TableOps._regroup(gx, TableOps._take(tg, [2, 2]), [2, 2])       # a repeated row
    @test ix(r, :codes) == [1, 1] && ix(r, :ngroups) == 1
    r = TableOps._regroup(gx, TableOps._take(tg, [5, 2, 5, 2]), [5, 2, 5, 2])
    @test ix(r, :codes) == [2, 1, 2, 1] && ix(r, :perm) == [2, 4, 1, 3]
    @test ix(r, :starts) == [1, 3, 5] && ix(r, :ngroups) == 2
    @test gf(TableOps._regroup(gx, tg, [1, 2, 3, 4, 5]), :index) !== gf(gx, :index)
    @test same_table(TableOps._regroup(gx, tg, [1, 2, 3, 4, 5]), gx)
    @test @inferred(TableOps._regroup(gx, tg, [1, 2, 3, 4, 5])) isa GroupedTable{Table}
    @test_throws BoundsError TableOps._regroup(gx, tg, [6])
    @test_throws BoundsError TableOps._regroup(gx, tg, [0])
    # unchanged input
    saved = map(f -> copy(gf(gf(gx, :index), f)), (:codes, :perm, :starts))
    TableOps._regroup(gx, TableOps._take(tg, [3, 4]), [3, 4])
    @test map(f -> gf(gf(gx, :index), f), (:codes, :perm, :starts)) == saved
end

@testset "grouped where" begin
    mean_(x) = sum(x) / length(x)
    r = where(gx, :x => each(>(2)))
    @test r isa GroupedTable && r.x == [3, 4, 5] && r.g == ["b", "a", "b"]  # table order
    @test gf(gf(r, :index), :codes) == [2, 1, 2] && gf(gf(r, :index), :starts) == [1, 2, 4]
    @test gf(gf(r, :index), :perm) == [2, 1, 3] && gf(r, :keys) == [:g]
    r = where(gx, :g => each(==("a")))                    # group b disappears
    @test r.x == [2, 4] && gf(gf(r, :index), :ngroups) == 1
    @test gf(gf(r, :index), :codes) == [1, 1]
    r = where(gx, t -> sum(t.x) > 6)                      # one value for the whole group
    @test r.x == [1, 3, 5] && gf(gf(r, :index), :ngroups) == 1
    r = where(gx, t -> sum(t.x) > 100)
    @test r isa GroupedTable && r.x == Int[] && gf(gf(r, :index), :ngroups) == 0
    @test gf(gf(r, :index), :starts) == [1]
    @test where(gx, :x => each(>(0)), t -> nrow(t) > 2).x == [1, 3, 5]
    # Each condition sees the whole group.
    @test where(gx, :x => each(>(2)), t -> nrow(t) > 2).x == [3, 5]
    @test where(gx, t -> nrow(t) > 2, :x => each(>(2))).x == [3, 5]
    @test where(gx, :x => each(x -> x > 2 ? true : missing)).x == [3, 4, 5]
    @test where(gx, :x => each(x -> x > 2 ? true : false)).x == [3, 4, 5]
    @test where(gx, :x => (x -> x .> mean_(x))).x == [4, 5]
    @test where(gx, [:x, :g] => (x, g) -> g .== "b").x == [1, 3, 5]
    @test where(gx, t -> missing).x == Int[] && where(gx, t -> true).x == tg.x
    @test where(gx, t -> false).x == Int[] && where(gx, t -> Bool[true]).x == tg.x
    @test where(gx, t -> t.x .> 2).x == [3, 4, 5]
    @test where(gx).x == tg.x && where(gx) === gx
    @test same_table(where(gx, :x => each(>(0))), gx)
    # a Bool column as a condition
    gb = group_by(Table(; g = [1, 1, 2], f = [true, false, true]), :g)
    @test where(gb, :f).g == [1, 2] && gf(gf(where(gb, :f), :index), :codes) == [1, 2]
    # missing keys
    gm2 = group_by(Table(; k = um(Int)[1, missing, 1, missing], v = [1, 2, 3, 4]), :k)
    r = where(gm2, t -> sum(t.v) > 5)
    @test isequal(r.k, [missing, missing]) && r.v == [2, 4]
    @test gf(gf(r, :index), :codes) == [1, 1] && gf(gf(r, :index), :ngroups) == 1
    r = where(gm2, :v => each(isodd))
    @test isequal(r.k, [1, 1]) && r.v == [1, 3] && gf(gf(r, :index), :ngroups) == 1
    r = where(gm2, :k => each(ismissing))
    @test isequal(r.k, [missing, missing]) && gf(gf(r, :index), :codes) == [1, 1]
    # a missing condition result drops the row or the group
    @test where(gm2, :k => each(x -> x === missing ? missing : true)).v == [1, 3]
    # NaN
    gn = group_by(Table(; g = [NaN, 1.0, NaN, 1.0], x = [NaN, 1.0, 2.0, NaN]), :g)
    @test isequal(where(gn, :x => each(isnan)).x, [NaN, NaN])
    @test where(gn, :x => each(>(0))).x == [1.0, 2.0]
    r = where(gn, t -> nrow(t) == 2)
    @test isequal(r.g, [NaN, 1.0, NaN, 1.0]) && gf(gf(r, :index), :ngroups) == 2
    @test isequal(where(gn, :g => each(isnan)).g, [NaN, NaN])
    # no rows, one row, one group, all missing, no groups
    gz = group_by(Table(; a = Int[], x = Int[]), :a)
    r = where(gz, :x => each(>(0)))
    @test r isa GroupedTable && nrow(r) == 0 && gf(gf(r, :index), :ngroups) == 0
    @test eltype(r.x) == Int && gf(r, :keys) == [:a]
    @test where(gz) === gz
    @test where(group_by(Table(; a = [1], x = [5]), :a), :x => each(>(1))).x == [5]
    @test nrow(where(group_by(Table(; a = [1], x = [5]), :a), :x => each(>(5)))) == 0
    @test where(group_by(Table(; a = [1, 1], x = [5, 6]), :a), :x => each(>(5))).x == [6]
    @test nrow(where(group_by(Table(; a = [1, 2], x = [missing, missing]), :a),
                     :x => each(>(1)))) == 0
    @test nrow(where(group_by(Table(; a = [1, 2], x = [1, 2]), :a), :x => each(>(5)))) == 0
    # no groups: acts as an ungrouped empty table
    @test msg(() -> where(Table(; a = Int[], x = Int[]), :x => (x -> sum(x) > 1))) !==
        nothing
    @test msg(() -> where(gz, :x => (x -> sum(x) > 1))) ==
        msg(() -> where(Table(; a = Int[], x = Int[]), :x => (x -> sum(x) > 1)))
    ez = Table(; a = Int[], x = Int[])
    @test msg(() -> where(ez, :zz => each(>(1)))) !== nothing
    @test msg(() -> where(gz, :zz => each(>(1)))) == msg(() -> where(ez, :zz => each(>(1))))
    @test msg(() -> where(ez, t -> 5)) !== nothing
    @test msg(() -> where(gz, t -> 5)) == msg(() -> where(ez, t -> 5))
    # Unicode and spaced names
    gu = group_by(Table(; 組 = ["a", "b", "a"], var"unit price" = [1, 2, 3]), :組)
    @test where(gu, Symbol("unit price") => each(>(1))).組 == ["b", "a"]
    @test where(gu, t -> sum(t.var"unit price") > 3).var"unit price" == [1, 3]
    # two keys
    g2k = group_by(Table(; a = [1, 1, 2, 2], b = ["x", "y", "x", "x"], v = 1:4), :a, :b)
    r = where(g2k, t -> nrow(t) > 1)
    @test r.v == [3, 4] && gf(gf(r, :index), :ngroups) == 1
    # sort = false keeps the group order of the original index
    g0 = group_by(tg, :g; sort = false)
    r = where(g0, :x => each(>(1)))
    @test r.x == [2, 3, 4, 5] && gf(gf(r, :index), :codes) == [2, 1, 2, 1]
    @test gf(gf(r, :index), :perm) == [2, 4, 1, 3]
    @test gf(gf(r, :index), :starts) == [1, 3, 5]
    r = where(g0, :x => each(==(2)))
    @test r.g == ["a"] && gf(gf(r, :index), :codes) == [1]
    # Sorted groups: the index equals a fresh group_by.
    rng = StableRNG(4); n = 1000
    d = Table(; g = [Base.rand(rng, 1:30) for _ in 1:n], x = collect(1:n))
    cnt = Dict{Int,Int}()
    for k in d.g
        cnt[k] = get(cnt, k, 0) + 1
    end
    keep = [cnt[k] >= 34 for k in d.g]
    got = where(group_by(d, :g), t -> nrow(t) >= 34)
    @test got.x == d.x[keep] && gf(gf(got, :index), :ngroups) == count(>=(34), values(cnt))
    @test resindex(got) == freshindex(got, true)
    for srt in (true, false), rep in 1:3
        m = 600
        dm = Table(; k1 = um(Int)[Base.rand(rng) < 0.1 ? missing : Base.rand(rng, 1:6)
                                  for _ in 1:m],
                     k2 = [Base.rand(rng, ("a", "b", "c")) for _ in 1:m],
                     f = [Base.rand(rng) < 0.6 for _ in 1:m], x = collect(1:m))
        for kk in ((:k1,), (:k2,), (:k1, :k2))
            gt = group_by(dm, kk...; sort = srt)
            r = where(gt, :f)
            @test r.x == dm.x[dm.f] && r isa GroupedTable
            # reference: partition by key, in the original group order
            ks = [Tuple(getproperty(dm, k)[i] for k in kk) for i in 1:m]
            gi0 = gf(gt, :index)
            old = Dict{Any,Int}(ks[i] => gi0.codes[i] for i in 1:m)
            alive = sort(unique(old[ks[i]] for i in 1:m if dm.f[i]))
            rank = Dict(c => j for (j, c) in enumerate(alive))
            @test gf(gf(r, :index), :codes) == [rank[old[ks[i]]] for i in 1:m if dm.f[i]]
            srt && @test resindex(r) == freshindex(r, true)
            # keep the groups of at least the median size
            c2 = Dict{Any,Int}()
            for k in ks
                c2[k] = get(c2, k, 0) + 1
            end
            sizes = sort(collect(values(c2)))
            thr = sizes[cld(length(sizes) + 1, 2)]
            @test 0 < count(>=(thr), sizes) < length(sizes)
            r2 = where(gt, t -> nrow(t) >= thr)
            @test r2.x == [dm.x[i] for i in 1:m if c2[ks[i]] >= thr]
            srt && @test resindex(r2) == freshindex(r2, true)
        end
    end
    # forms, input unchanged, types
    @test same_table(check_forms_agree(where, gx, :x => each(>(2))),
                     where(gx, :x => each(>(2))))
    @test same_table(gx |> where(t -> sum(t.x) > 6), where(gx, t -> sum(t.x) > 6))
    @test gx |> where() === gx
    check_grouped_input_unchanged(g -> where(g, :x => each(>(2))), gx)
    check_grouped_input_unchanged(g -> where(g, t -> sum(t.x) > 6), gx)
    check_input_unchanged(x -> where(group_by(x, :g), :x => each(>(2))), tg)
    zw = check_grouped_input_unchanged(g -> where(g, :x => (x -> (x .= 0; x .> -1))), gx)
    @test zw.x == [1, 2, 3, 4, 5] && tg.x == [1, 2, 3, 4, 5]
    @test gf(gf(where(gx, :x => each(>(2))), :parent), :columns)[2] !== tg.x
    check_concrete_eltypes(where(gx, :x => each(>(2))))
    check_concrete_eltypes(where(gm2, :v => each(isodd)))
    # inner pieces
    k0 = fill(true, 2)
    @test @inferred(TableOps._and!(k0, [true, false], 1, (gx, 1))) === k0
    @test k0 == [true, false]
    @test msg(() -> TableOps._and!(fill(true, 2), Any[true, 7], 3, (gx, 2))) ==
        "where: a condition must give true, false or missing. Got condition 3 gave 7 " *
        "of type Int64 in row 2 of group g = \"b\". Return Bool values, for example " *
        ":x => each(>(1))."
    @test msg(() -> TableOps._and!(fill(true, 2), Any[true, 7], 3, nothing)) ==
        "where: a condition must give true, false or missing. Got condition 3 gave 7 " *
        "of type Int64 in row 2. Return Bool values, for example :x => each(>(1))."
    @test msg(() -> TableOps._andcond!(fill(true, 2), 1.5, 1, true, (gx, 1))) ==
        "where: a condition must give true, false or missing. Got condition 1 gave 1.5 " *
        "of type Float64 in group g = \"a\". Return Bool values, for example " *
        ":x => each(>(1))."
    # errors name the group
    @test msg(() -> where(gx, :x => (x -> sum(x) > 6))) ==
        "where: a condition on columns must give one value per row. Got condition 1 " *
        "gave false for 2 rows in group g = \"a\". Write :x => each(f) to test each " *
        "value, or a function of the table such as t -> … for one value for the whole " *
        "group."
    @test msg(() -> where(gx, :x => (x -> true), :x => each(>(0)))) ==
        "where: a condition on columns must give one value per row. Got condition 1 " *
        "gave true for 2 rows in group g = \"a\". Write :x => each(f) to test each " *
        "value, or a function of the table such as t -> … for one value for the whole " *
        "group."
    @test msg(() -> where(gx, :x => each(>(0)), :x => (x -> missing))) ==
        "where: a condition on columns must give one value per row. Got condition 2 " *
        "gave missing for 2 rows in group g = \"a\". Write :x => each(f) to test each " *
        "value, or a function of the table such as t -> … for one value for the whole " *
        "group."
    @test msg(() -> where(gx, :x => each(identity))) ==
        "where: a condition must give true, false or missing. Got condition 1 gave 2 " *
        "of type Int64 in row 1 of group g = \"a\". Return Bool values, for example " *
        ":x => each(>(1))."
    @test msg(() -> where(gx, t -> 5)) ==
        "where: a condition must give true, false or missing. Got condition 1 gave 5 " *
        "of type Int64 in group g = \"a\". Return Bool values, for example " *
        ":x => each(>(1))."
    @test msg(() -> where(gx, :x => (x -> length(x) == 3 ? Any[true, 7, true] :
                                          fill(true, length(x))))) ==
        "where: a condition must give true, false or missing. Got condition 1 gave 7 " *
        "of type Int64 in row 2 of group g = \"b\". Return Bool values, for example " *
        ":x => each(>(1))."
    @test msg(() -> where(gx, :x => each(>(0)), t -> "yes")) ==
        "where: a condition must give true, false or missing. Got condition 2 gave " *
        "\"yes\" of type String in group g = \"a\". Return Bool values, for example " *
        ":x => each(>(1))."
    @test msg(() -> where(gx, :x => (x -> Bool[true, false, true]))) ==
        "where: a condition has the wrong length. Got condition 1 has 3 rows, the " *
        "group g = \"a\" has 2. Return one value per row, or use :x => each(f)."
    @test msg(() -> where(gx, t -> [true, false, true, false])) ==
        "where: a condition has the wrong length. Got condition 1 has 4 rows, the " *
        "group g = \"a\" has 2. Return one true or false per row, or a single one for " *
        "every row."
    @test msg(() -> where(gx, t -> Bool[])) ==
        "where: a condition has the wrong length. Got condition 1 has 0 rows, the " *
        "group g = \"a\" has 2. Return one true or false per row, or a single one for " *
        "every row."
    @test msg(() -> where(gm2, :v => (x -> Bool[true]))) ==
        "where: a condition on columns must give one value per row. Got condition 1 " *
        "gave true for 2 rows in group k = 1. Write :x => each(f) to test each value, " *
        "or a function of the table such as t -> … for one value for the whole group."
    @test msg(() -> where(gm2, t -> t.v[1:0])) ==
        "where: a condition has the wrong length. Got condition 1 has 0 rows, the " *
        "group k = 1 has 2. Return one true or false per row, or a single one for " *
        "every row."
    @test msg(() -> where(g2k, t -> 7)) ==
        "where: a condition must give true, false or missing. Got condition 1 gave 7 " *
        "of type Int64 in group a = 1, b = \"x\". Return Bool values, for example " *
        ":x => each(>(1))."
    @test msg(() -> where(tg, :x => (x -> sum(x) > 6))) ==
        "where: a condition on columns must give one value per row. Got condition 1 " *
        "gave true for 5 rows. Write :x => each(f) to test each value, or a function " *
        "of the table such as t -> … for one value for the whole table."
    @test msg(() -> where(tg, :x => each(>(0)), :x => (x -> Bool[true, false]))) ==
        "where: a condition has the wrong length. Got condition 2 has 2 rows, the " *
        "table has 5. Return one value per row, or use :x => each(f)."
    @test msg(() -> where(tg, :x => each(identity))) ==
        "where: a condition must give true, false or missing. Got condition 1 gave 1 " *
        "of type Int64 in row 1. Return Bool values, for example :x => each(>(1))."
    @test msg(() -> where(tg, t -> 5)) ==
        "where: a condition must give true, false or missing. Got condition 1 gave 5 " *
        "of type Int64. Return Bool values, for example :x => each(>(1))."
    @test msg(() -> where(tg, :zz => each(>(1)))) !== nothing
    @test msg(() -> where(gx, :zz => each(>(1)))) == msg(() -> where(tg, :zz => each(>(1))))
    @test msg(() -> where(tg; a = 1)) !== nothing
    @test msg(() -> where(gx; a = 1)) == msg(() -> where(tg; a = 1))
    @test msg(() -> where(tg, 5)) !== nothing
    @test msg(() -> where(gx, 5)) == msg(() -> where(tg, 5))
    # a renamed key: the label uses the new name
    gr = rename(gx; k = :g)
    @test gf(where(gr, :x => each(>(2))), :keys) == [:k]
    @test msg(() -> where(gr, t -> 5)) ==
        "where: a condition must give true, false or missing. Got condition 1 gave 5 " *
        "of type Int64 in group k = \"a\". Return Bool values, for example " *
        ":x => each(>(1))."
    # the same checks in a group of the pipe form
    @test msg(() -> gx |> where(t -> 5)) == msg(() -> where(gx, t -> 5))
end

@testset "mixes element types inside a group" begin
    gq = group_by(Table(; g = ["a", "b"], x = [1, 2]), :g)
    @test msg(() -> TableOps._groupvec(:mutate, :z, Any[1, 2.0], 2, (gq, 2))) ==
        "mutate: a column mixes element types. Got z holds Int64 and Float64 in group " *
        "g = \"b\". Give the column one element type, for example by converting the " *
        "values."
    @test msg(() -> TableOps._groupvec(:mutate, :z, Any[1, 2.0], 2, nothing)) ==
        "mutate: a column mixes element types. Got z holds Int64 and Float64. " *
        "Give the column one element type, for example by converting the values."
    @test msg(() -> mutate(gq; z = :x => (x -> Any[x[1], "s"]))) ==
        "mutate: a column mixes element types. Got z holds Int64 and String in group " *
        "g = \"a\". Give the column one element type, for example by converting the " *
        "values."
    @test msg(() -> mutate(Table(; x = [1]); z = :x => (x -> Any[x[1], "s"]))) ==
        "mutate: a column mixes element types. Got z holds Int64 and String. " *
        "Give the column one element type, for example by converting the values."
end

@testset "grouped distinct" begin
    ix(r, f) = getfield(getfield(r, :index), f)
    u = Table(; g = ["a", "a", "b", "b"], v = [1, 1, 1, 2])
    gu = group_by(u, :g)
    r_all = distinct(gu, :g, :v)
    r = r_all
    @test r isa GroupedTable && r.g == ["a", "b", "b"] && r.v == [1, 1, 2]
    @test ix(r, :codes) == [1, 2, 2] && ix(r, :starts) == [1, 2, 4]
    @test same_table(distinct(gu), r) && same_table(distinct(gu, everything()), r)
    r = distinct(gu, :g; keep_all = true)
    @test r isa GroupedTable && r.g == ["a", "b"] && r.v == [1, 1]
    @test ix(r, :codes) == [1, 2] && names(r) == [:g, :v]
    @test names(distinct(gu, :v, :g)) == [:v, :g]
    @test distinct(gu, :v, :g).v == [1, 1, 2]
    @test names(distinct(gu, :g)) == [:g] && distinct(gu, :g).g == ["a", "b"]
    @test names(distinct(gu, :g, :v; keep_all = true)) == [:g, :v]
    @test distinct(gu, :g) isa GroupedTable && gf(distinct(gu, :g), :keys) == [:g]
    # the same value in two groups stays in both
    @test distinct(gu, :g, :v).v == [1, 1, 2]
    # missing keys and values
    gk = group_by(Table(; k = um(Int)[missing, 1, missing, 1],
                          v = um(Int)[1, 1, 1, missing]), :k)
    r = distinct(gk, :k, :v)
    @test isequal(r.k, [missing, 1, 1]) && isequal(r.v, [1, 1, missing])
    @test ix(r, :codes) == [2, 1, 1] && ix(r, :ngroups) == 2
    # NaN and -0.0 keys
    gnn = group_by(Table(; g = [NaN, NaN, 0.0, -0.0], v = [1, 1, 2, 2]), :g)
    r = distinct(gnn, :g, :v)
    @test isequal(r.g, [NaN, 0.0]) && r.v == [1, 2] && ix(r, :ngroups) == 2
    # no rows, one row, one group, two keys
    @test distinct(group_by(Table(; a = Int[], v = Int[]), :a)).a == Int[]
    @test ix(distinct(group_by(Table(; a = Int[], v = Int[]), :a)), :ngroups) == 0
    @test distinct(group_by(Table(; a = [1], v = [2]), :a)).v == [2]
    r = distinct(group_by(Table(; a = [1, 1, 1], v = [2, 2, 3]), :a))
    @test r.v == [2, 3] && ix(r, :codes) == [1, 1]
    g2k = group_by(Table(; a = [1, 1, 1, 2], b = ["x", "x", "y", "x"], v = [1, 1, 1, 1]),
                   :a, :b)
    r = distinct(g2k, :a, :b)
    @test r.a == [1, 1, 2] && r.b == ["x", "y", "x"] && ix(r, :ngroups) == 3
    @test msg(() -> distinct(g2k, :a, :v)) ==
        "distinct: a group column is missing from the picks. Got :b. Pick it too, or " *
        "call ungroup first."
    @test msg(() -> distinct(g2k, :b, :v)) ==
        "distinct: a group column is missing from the picks. Got :a. Pick it too, or " *
        "call ungroup first."
    # Unicode and spaced names
    gw = group_by(Table(; 組 = ["a", "b", "a", "a"], var"unit price" = [1, 1, 1, 2]), :組)
    r = distinct(gw)
    @test r.組 == ["a", "b", "a"] && r.var"unit price" == [1, 1, 2]
    @test msg(() -> distinct(gw, Symbol("unit price"))) ==
        "distinct: a group column is missing from the picks. Got :組. Pick it too, or " *
        "call ungroup first."
    # errors
    @test msg(() -> distinct(gu, :v)) ==
        "distinct: a group column is missing from the picks. Got :g. Pick it too, or " *
        "call ungroup first."
    @test msg(() -> distinct(gu, :v; keep_all = true)) == msg(() -> distinct(gu, :v))
    @test msg(() -> distinct(u; keep_all = 1)) !== nothing
    @test msg(() -> distinct(gu; keep_all = 1)) == msg(() -> distinct(u; keep_all = 1))
    @test msg(() -> distinct(u, :zz)) !== nothing
    @test msg(() -> distinct(gu, :zz)) == msg(() -> distinct(u, :zz))
    @test msg(() -> distinct(u, startswith("zz"))) !== nothing
    @test msg(() -> distinct(gu, startswith("zz"))) ==
        msg(() -> distinct(u, startswith("zz")))
    # forms, input unchanged, types
    @test same_table(check_forms_agree(distinct, gu, :g, :v), r_all)
    @test same_table(gu |> distinct(), r_all)
    check_grouped_input_unchanged(g -> distinct(g, :g, :v), gu)
    check_grouped_input_unchanged(g -> distinct(g; keep_all = true), gu)
    check_input_unchanged(x -> distinct(group_by(x, :g), :g, :v), u)
    check_concrete_eltypes(r_all)
    check_concrete_eltypes(distinct(gk, :k, :v))
    @test gf(gf(r_all, :parent), :columns)[1] !== u.g
    # The index equals a fresh group_by, both sort modes.
    rng = StableRNG(11)
    for srt in (true, false), rep in 1:3
        m = 500
        dm = Table(; k1 = um(Int)[Base.rand(rng) < 0.1 ? missing : Base.rand(rng, 1:5)
                                  for _ in 1:m],
                     k2 = [Base.rand(rng, ("a", "b")) for _ in 1:m],
                     v = [Base.rand(rng, 1:4) for _ in 1:m], w = collect(1:m))
        for kk in ((:k1,), (:k1, :k2))
            gt = group_by(dm, kk...; sort = srt)
            picks = (kk..., :v)
            r = distinct(gt, picks...; keep_all = true)
            seen = Set{Any}(); rows = Int[]
            for i in 1:m
                k = Tuple(getproperty(dm, p)[i] for p in picks)
                k in seen || (push!(seen, k); push!(rows, i))
            end
            @test r.w == dm.w[rows] && r isa GroupedTable
            @test resindex(r) == freshindex(r, srt)
            r2 = distinct(gt, picks...)
            @test names(r2) == [picks...] && r2.v == dm.v[rows]
            @test resindex(r2) == freshindex(r2, srt)
        end
    end
end

ts = Table(; g = ["b", "a", "b", "a", "b"], x = [5, 1, 3, 2, 4])
gs = group_by(ts, :g)
struct FirstRNG end
Base.rand(::FirstRNG, r::UnitRange{Int}) = first(r)

@testset "_pickrows" begin
    @test TableOps._pickrows(gs, (g, a, b) -> 1:1) == [2, 1]
    @test TableOps._pickrows(gs, (g, a, b) -> (b - a + 1):-1:1) == [4, 2, 5, 3, 1]
    @test TableOps._pickrows(gs, (g, a, b) -> Int[]) == Int[]
    @test TableOps._pickrows(gs, (g, a, b) -> [g]) == [2, 3]
    @test @inferred(TableOps._pickrows(gs, (g, a, b) -> 1:1)) isa Vector{Int}
    gz = group_by(Table(; a = Int[]), :a)
    @test TableOps._pickrows(gz, (g, a, b) -> 1:1) == Int[]
end

@testset "row checks with a group" begin
    @test @inferred(TableOps._checkrows(2:3, 5, nothing)) === nothing
    @test TableOps._checkrows([1, 2], 2, (gs, 1)) === nothing
    @test msg(() -> TableOps._checkrows([3], 2, (gs, 1))) ==
        "slice: row number out of range. Got 3 in group g = \"a\". " *
        "The group has 2 rows, numbered 1 to 2."
    @test msg(() -> TableOps._checkrows([1, 0], 3, (gs, 2))) ==
        "slice: row number out of range. Got 0 in group g = \"b\". " *
        "The group has 3 rows, numbered 1 to 3."
    @test msg(() -> TableOps._checkrows([3], 2, nothing)) ==
        "slice: row number out of range. Got 3. The table has 2 rows, numbered 1 to 2."
    @test msg(() -> TableOps._checkrows([1], 0, nothing)) ==
        "slice: row number out of range. Got 1. The table has no rows."
    # the ranking on a view, with and without a group
    v = view([9, 5, 1, 3, 1, 8], 2:5)
    @test TableOps._minmax_rows(:slice_min, v, :x, 1, true, false) == [2, 4]
    @test TableOps._minmax_rows(:slice_min, v, :x, 1, false, false) == [2]
    @test TableOps._minmax_rows(:slice_max, v, :x, 2, true, true) == [1, 3]
    vm = view(um(Int)[9, missing, 1, missing], 2:4)
    @test TableOps._minmax_rows(:slice_min, vm, :x, 1, true, false) == [2]
    @test msg(() -> TableOps._minmax_rows(:slice_min, vm, :x, 2, true, false)) ==
        "slice_min: too few values that are not missing. Got x has 1 of them, n = 2. " *
        "Use n = 1 or less, or drop the missing rows first with " *
        "where(t, :x => each(!ismissing))."
    @test msg(() -> TableOps._minmax_rows(:slice_min, vm, :x, 2, true, false, (gs, 2))) ==
        "slice_min: too few values that are not missing. Got x has 1 of them in group " *
        "g = \"b\", n = 2. Use a smaller n, or drop the missing rows first with " *
        "where(gt, :x => each(!ismissing))."
    @test msg(() -> TableOps._minmax_rows(:slice_max, vm, :zz, 2, true, true, (gs, 1))) ==
        "slice_max: too few values that are not missing. Got zz has 1 of them in group " *
        "g = \"a\", n = 2. Use a smaller n, or drop the missing rows first with " *
        "where(gt, :zz => each(!ismissing))."
    @test @inferred(TableOps._minmax_rows(:slice_min, view([3, 1, 2], 1:3), :x, 1, true,
                                          false, (gs, 1))) isa Vector{Int}
end

@testset "grouped slice" begin
    @test slice_head(gs; n = 1).x == [1, 5] && slice_head(gs; n = 1).g == ["a", "b"]
    @test slice_head(gs; n = 2).x == [1, 2, 5, 3]                       # group by group
    @test slice_head(gs; n = 10).x == [1, 2, 5, 3, 4]
    @test slice_head(gs; n = 0).x == Int[]
    @test gf(gf(slice_head(gs; n = 0), :index), :ngroups) == 0
    @test slice_tail(gs; n = 2).x == [1, 2, 3, 4]
    @test slice_tail(gs; n = 1).x == [2, 4]
    @test slice_tail(gs; n = 10).x == [1, 2, 5, 3, 4]
    @test slice_tail(gs; n = 0).x == Int[]
    @test slice_head(gs; n = typemax(Int)).x == [1, 2, 5, 3, 4]
    @test slice_tail(gs; n = typemax(Int)).x == [1, 2, 5, 3, 4]
    r = slice_head(gs; n = 2)
    @test r isa GroupedTable && gf(r, :keys) == [:g]
    @test gf(gf(r, :index), :codes) == [1, 1, 2, 2]
    @test gf(gf(r, :index), :starts) == [1, 3, 5]
    @test gf(gf(r, :index), :perm) == [1, 2, 3, 4]
    @test slice(gs, 2).x == [2, 3] && slice(gs, [2, 1]).x == [2, 1, 3, 5]
    @test slice(gs, 1:2).x == [1, 2, 5, 3] && slice(gs, [1, 1]).x == [1, 1, 5, 5]
    @test slice(gs, UInt8[2]).x == [2, 3] && slice(gs, Int128[1]).x == [1, 5]
    @test slice(gs, Int[]).x == Int[] && gf(gf(slice(gs, Int[]), :index), :ngroups) == 0
    r = slice(gs, [2, 2])
    @test gf(gf(r, :index), :codes) == [1, 1, 2, 2] && r.g == ["a", "a", "b", "b"]
    @test slice_min(gs, :x).x == [1, 3] && slice_max(gs, :x).x == [2, 5]
    @test slice_min(gs, :x; n = 2).x == [1, 2, 3, 4]
    @test slice_max(gs, :x; n = 2).x == [2, 1, 5, 4]
    @test slice_min(gs, :x; n = 0).x == Int[]
    @test gf(gf(slice_min(gs, :x; n = 0), :index), :ngroups) == 0
    tv = Table(; g = ["a", "a", "a", "b"], x = [1, 1, 2, 7]); gv = group_by(tv, :g)
    @test slice_min(gv, :x).x == [1, 1, 7]
    @test slice_min(gv, :x; with_ties = false).x == [1, 7]
    @test slice_max(gv, :x; n = 5).x == [2, 1, 1, 7]                      # n over the size
    @test slice_max(gv, :x; n = 1).x == [2, 7]
    @test slice_max(gv, "x"; n = 2).x == [2, 1, 1, 7]
    @test gf(gf(slice_min(gv, :x), :index), :codes) == [1, 1, 2]
    @test slice_sample(gs; n = 1, rng = FirstRNG()).x == [1, 5]           # first of each
    @test slice_sample(gs; n = 2, rng = FirstRNG()).g == ["a", "a", "b", "b"]
    s = slice_sample(gs; n = 2, rng = StableRNG(1))
    @test nrow(s) == 4 && s isa GroupedTable && s.g == ["a", "a", "b", "b"]
    @test sort(s.x[1:2]) == [1, 2] && length(unique(s.x[3:4])) == 2
    @test all(in([5, 3, 4]), s.x[3:4])
    @test gf(gf(s, :index), :codes) == [1, 1, 2, 2]
    @test slice_sample(gs; n = 2, rng = StableRNG(1)).x ==
        slice_sample(gs; n = 2, rng = StableRNG(1)).x
    # one rng advances group by group
    for rep in (false, true), n in (1, 2, 3)
        rep || n > 2 && continue
        r1 = StableRNG(7)
        ref = vcat((slice_sample(Table(; x = xs); n, rng = r1, replace = rep).x
                    for xs in ([1, 2], [5, 3, 4]))...)
        got = slice_sample(gs; n, rng = StableRNG(7), replace = rep)
        @test got.x == ref && nrow(got) == 2n
    end
    s = slice_sample(gs; n = 4, rng = StableRNG(2), replace = true)
    @test nrow(s) == 8 && s.g == [fill("a", 4); fill("b", 4)]
    @test all(in([1, 2]), s.x[1:4]) && all(in([5, 3, 4]), s.x[5:8])
    @test nrow(slice_sample(gs; n = 0, rng = StableRNG(2))) == 0
    @test gf(gf(slice_sample(gs; n = 0, rng = StableRNG(2)), :index), :ngroups) == 0
    # missing, NaN, all missing
    gm = group_by(Table(; g = ["a", "a", "b"], x = um(Int)[1, missing, 2]), :g)
    @test slice_min(gm, :x).x == [1, 2] && slice_max(gm, :x).x == [1, 2]
    @test slice_min(gm, :x; n = 0).x == Int[]
    gm2 = group_by(Table(; g = ["a", "a", "a", "b"],
                           x = um(Int)[missing, 3, 3, missing]), :g)
    @test slice_min(gm2, :x; n = 0).x == Int[]
    @test nrow(slice_min(gm2, :x; n = 0)) == 0
    @test isequal(slice_min(group_by(Table(; g = [1, 1, 1], x = [missing, 5, 4]), :g),
                            :x).x, [4])
    @test msg(() -> slice_min(gm2, :x)) ==
        "slice_min: too few values that are not missing. Got x has 0 of them in group " *
        "g = \"b\", n = 1. Use a smaller n, or drop the missing rows first with " *
        "where(gt, :x => each(!ismissing))."
    @test msg(() -> slice_max(gm2, :x; n = 3)) ==
        "slice_max: too few values that are not missing. Got x has 2 of them in group " *
        "g = \"a\", n = 3. Use a smaller n, or drop the missing rows first with " *
        "where(gt, :x => each(!ismissing))."
    gam = group_by(Table(; g = ["a"], x = [missing]), :g)
    @test msg(() -> slice_min(gam, :x)) ==
        "slice_min: too few values that are not missing. Got x has 0 of them in group " *
        "g = \"a\", n = 1. Use a smaller n, or drop the missing rows first with " *
        "where(gt, :x => each(!ismissing))."
    @test nrow(slice_max(gam, :x; n = 0)) == 0
    gn = group_by(Table(; g = ["a", "a", "a", "b", "b"],
                          x = [NaN, 1.0, Inf, -0.0, 0.0]), :g)
    @test slice_min(gn, :x).x == [1.0, -0.0, 0.0]            # -0.0 and 0.0 tie
    @test isequal(slice_max(gn, :x).x, [NaN, -0.0, 0.0])
    @test isequal(slice_max(gn, :x; n = 2).x, [NaN, Inf, -0.0, 0.0])
    @test slice_min(gn, :x; with_ties = false).x == [1.0, -0.0]
    # no rows, one row, one group, small groups, no groups
    gz = group_by(Table(; a = Int[], x = Int[]), :a)
    ez = Table(; a = Int[], x = Int[])
    for f in (g -> slice_head(g; n = 1), g -> slice_tail(g; n = 1),
              g -> slice_min(g, :x), g -> slice_max(g, :x; n = 2),
              g -> slice_sample(g; n = 0, rng = FirstRNG()), g -> slice(g, Int[]))
        r = f(gz)
        @test r isa GroupedTable && nrow(r) == 0 && gf(gf(r, :index), :ngroups) == 0
        @test gf(r, :keys) == [:a] && eltype(r.x) == Int
        @test gf(gf(r, :index), :starts) == [1]
    end
    @test msg(() -> slice(gz, 1)) == msg(() -> slice(ez, 1))
    @test msg(() -> slice(gz, 1)) ==
        "slice: row number out of range. Got 1. The table has no rows."
    @test msg(() -> slice_sample(gz; n = 1, rng = FirstRNG())) ==
        msg(() -> slice_sample(ez; n = 1, rng = FirstRNG()))
    @test msg(() -> slice_sample(gz; n = 1, rng = FirstRNG())) !== nothing
    @test msg(() -> slice_min(gz, :zz)) == msg(() -> slice_min(ez, :zz))
    @test msg(() -> slice_min(gz, :zz)) !== nothing
    @test nrow(slice_head(group_by(Table(; a = Int[]), :a); n = 1)) == 0
    @test slice_head(group_by(Table(; a = [1], x = [9]), :a); n = 3).x == [9]
    @test slice_tail(group_by(Table(; a = [1], x = [9]), :a); n = 3).x == [9]
    @test slice(group_by(Table(; a = [1], x = [9]), :a), 1).x == [9]
    @test slice_min(group_by(Table(; a = [1], x = [9]), :a), :x; n = 4).x == [9]
    @test slice_sample(group_by(Table(; a = [1], x = [9]), :a); n = 1,
                       rng = StableRNG(1)).x == [9]
    gone = group_by(Table(; a = [1, 1, 1], x = [3, 1, 2]), :a)
    @test slice_head(gone; n = 2).x == [3, 1] && slice_min(gone, :x; n = 2).x == [1, 2]
    gsm = group_by(Table(; a = [1, 2, 3], x = [3, 1, 2]), :a)
    @test slice_head(gsm; n = 5).x == [3, 1, 2] && slice(gsm, 1).x == [3, 1, 2]
    @test slice_sample(gsm; n = 1, rng = StableRNG(3)).x == [3, 1, 2]
    # two keys, sort = false, missing keys
    g2k = group_by(Table(; a = [1, 1, 2, 2, 1], b = ["x", "y", "x", "x", "x"],
                           v = 1:5), :a, :b)
    @test slice_head(g2k; n = 1).v == [1, 2, 3]
    @test slice_tail(g2k; n = 1).v == [5, 2, 4]
    r = slice_head(g2k; n = 5)
    @test r.v == [1, 5, 2, 3, 4] && gf(gf(r, :index), :codes) == [1, 1, 2, 3, 3]
    g0 = group_by(ts, :g; sort = false)                        # b first
    @test slice_head(g0; n = 1).x == [5, 1] && slice_min(g0, :x).x == [3, 1]
    @test gf(gf(slice_head(g0; n = 1), :index), :codes) == [1, 2]
    gmk = group_by(Table(; k = um(Int)[missing, 1, missing, 1], v = [1, 2, 3, 4]), :k)
    r = slice_head(gmk; n = 1)
    @test isequal(r.k, [1, missing]) && r.v == [2, 1]
    @test isequal(slice_tail(gmk; n = 1).k, [1, missing])
    # Unicode and spaced names
    gu = group_by(Table(; 組 = ["a", "b", "a"], var"unit price" = [1, 2, 3]), :組)
    @test slice_tail(gu; n = 1).var"unit price" == [3, 2]
    @test slice_min(gu, Symbol("unit price")).var"unit price" == [1, 2]
    @test slice_max(gu, "unit price").var"unit price" == [3, 2]
    @test slice(gu, 1).var"unit price" == [1, 2]
    # forms, input unchanged, types
    @test same_table(check_forms_agree(slice_head, gs; n = 1), slice_head(gs; n = 1))
    @test same_table(check_forms_agree(slice_tail, gs; n = 2), slice_tail(gs; n = 2))
    @test same_table(gs |> slice_min(:x), slice_min(gs, :x))
    @test same_table(gs |> slice_max(:x; n = 2, with_ties = false),
                     slice_max(gs, :x; n = 2, with_ties = false))
    @test same_table(slice(2)(gs), slice(gs, 2))
    @test same_table(gs |> slice(1:2), slice(gs, 1:2))
    @test same_table(slice_sample(; n = 2, rng = StableRNG(5))(gs),
                     slice_sample(gs; n = 2, rng = StableRNG(5)))
    check_grouped_input_unchanged(g -> (slice_head(g; n = 1); slice_tail(g; n = 1);
                                        slice_min(g, :x); slice_max(g, :x); slice(g, 1);
                                        slice_sample(g; n = 1, rng = StableRNG(1))), gs)
    check_input_unchanged(x -> slice_head(group_by(x, :g); n = 1), ts)
    @test gf(gf(slice_head(gs; n = 1), :parent), :columns)[2] !== ts.x
    @test gf(gf(slice(gs, 1), :parent), :columns)[1] !== ts.g
    check_concrete_eltypes(slice_min(gs, :x))
    check_concrete_eltypes(slice_head(gs; n = 1))
    check_concrete_eltypes(slice_sample(gs; n = 2, rng = StableRNG(1)))
    check_concrete_eltypes(slice_min(gm, :x))
    @test @inferred(TableOps._slice_head(gs, 2)) isa GroupedTable{Table}
    @test @inferred(TableOps._slice_tail(gs, 2)) isa GroupedTable{Table}
    @test @inferred(TableOps._slice(gs, 1:2)) isa GroupedTable{Table}
    @test @inferred(TableOps._slice_minmax(:slice_min, gs, :x, 1, true, false)) isa
        GroupedTable{Table}
    @test @inferred(TableOps._slice_sample(gs, 1, FirstRNG(), false)) isa
        GroupedTable{Table}
    # errors name the group
    @test msg(() -> slice(gs, 3)) ==
        "slice: row number out of range. Got 3 in group g = \"a\". " *
        "The group has 2 rows, numbered 1 to 2."
    @test msg(() -> slice(gs, 0)) ==
        "slice: row number out of range. Got 0 in group g = \"a\". " *
        "The group has 2 rows, numbered 1 to 2."
    @test msg(() -> slice(gs, [1, -1])) ==
        "slice: row number out of range. Got -1 in group g = \"a\". " *
        "The group has 2 rows, numbered 1 to 2."
    @test msg(() -> slice(gs, UInt8[3])) ==
        "slice: row number out of range. Got 0x03 in group g = \"a\". " *
        "The group has 2 rows, numbered 1 to 2."
    @test msg(() -> slice(gv, 2)) ==                         # b has one row
        "slice: row number out of range. Got 2 in group g = \"b\". " *
        "The group has 1 rows, numbered 1 to 1."
    @test msg(() -> slice(g2k, 3)) ==
        "slice: row number out of range. Got 3 in group a = 1, b = \"x\". " *
        "The group has 2 rows, numbered 1 to 2."
    @test msg(() -> slice(gu, 2)) ==
        "slice: row number out of range. Got 2 in group 組 = \"b\". " *
        "The group has 1 rows, numbered 1 to 1."
    @test msg(() -> slice(gmk, 3)) ==
        "slice: row number out of range. Got 3 in group k = 1. " *
        "The group has 2 rows, numbered 1 to 2."
    @test msg(() -> slice(group_by(Table(; k = um(Int)[missing, 1], v = [1, 2]), :k), 2)) ==
        "slice: row number out of range. Got 2 in group k = 1. " *
        "The group has 1 rows, numbered 1 to 1."
    @test msg(() -> slice(gs, [true, false])) == msg(() -> slice(ts, [true, false]))
    @test msg(() -> slice(gs, [true, false])) !== nothing
    @test msg(() -> slice(gs, 1.5)) == msg(() -> slice(ts, 1.5))
    @test msg(() -> slice(gs, 1.5)) !== nothing
    @test msg(() -> slice_min(gs, :x; n = 0)) === nothing
    @test msg(() -> slice_min(group_by(Table(; g = ["a", "a", "b"],
                                               x = um(Int)[1, 2, missing]), :g), :x)) ==
        "slice_min: too few values that are not missing. Got x has 0 of them in group " *
        "g = \"b\", n = 1. Use a smaller n, or drop the missing rows first with " *
        "where(gt, :x => each(!ismissing))."
    @test msg(() -> slice_sample(gs; n = 3, rng = StableRNG(1))) ==
        "slice_sample: n is larger than the number of rows. Got n = 3 with 2 rows in " *
        "group g = \"a\". Use a smaller n, or replace = true to sample with replacement."
    @test msg(() -> slice_sample(gv; n = 2, rng = StableRNG(1))) ==
        "slice_sample: n is larger than the number of rows. Got n = 2 with 1 rows in " *
        "group g = \"b\". Use a smaller n, or replace = true to sample with replacement."
    @test msg(() -> TableOps._slice_sample(gs, 3, StableRNG(1), false, 99)) ==
        "slice_sample: n is larger than the number of rows. Got n = 99 with 2 rows in " *
        "group g = \"a\". Use a smaller n, or replace = true to sample with replacement."
    @test msg(() -> slice_sample(gs; n = 3, rng = StableRNG(1), replace = true)) === nothing
    r = StableRNG(1)
    @test msg(() -> slice_sample(gs; n = 3, rng = r)) !== nothing
    @test Base.rand(r) == Base.rand(StableRNG(1))               # the error drew nothing
    @test msg(() -> slice_head(gs; n = -1)) == msg(() -> slice_head(ts; n = -1))
    @test msg(() -> slice_head(gs; n = -1)) !== nothing
    @test msg(() -> slice_tail(gs; n = 1.5)) == msg(() -> slice_tail(ts; n = 1.5))
    @test msg(() -> slice_head(gs)) == msg(() -> slice_head(ts))
    @test msg(() -> slice_sample(gs; n = 1)) == msg(() -> slice_sample(ts; n = 1))
    @test msg(() -> slice_sample(gs; n = 1)) !== nothing
    @test msg(() -> slice_sample(gs; n = 1, rng = 5)) ==
        msg(() -> slice_sample(ts; n = 1, rng = 5))
    @test msg(() -> slice_sample(gs; n = 1, rng = FirstRNG(), replace = 1)) ==
        msg(() -> slice_sample(ts; n = 1, rng = FirstRNG(), replace = 1))
    @test msg(() -> slice_min(gs, :zz)) == msg(() -> slice_min(ts, :zz))
    @test msg(() -> slice_min(gs, :zz)) !== nothing
    @test msg(() -> slice_min(gs, 5)) == msg(() -> slice_min(ts, 5))
    @test msg(() -> slice_min(gs, :x; with_ties = 1)) ==
        msg(() -> slice_min(ts, :x; with_ties = 1))
    cx = group_by(Table(; g = [1, 1], c = [1 + 2im, 3 + 4im]), :g)
    @test msg(() -> slice_min(cx, :c)) ==
        msg(() -> slice_min(Table(; g = [1, 1], c = [1 + 2im, 3 + 4im]), :c))
    @test msg(() -> slice_min(cx, :c)) !== nothing
    # the same checks in the pipe form
    @test msg(() -> gs |> slice(3)) == msg(() -> slice(gs, 3))
    @test msg(() -> gs |> slice_min(:x; n = 3, with_ties = false)) === nothing
end

# Reference: partition by key, in group order.
function ref_slice(ks, v, srt, n, verb, ties)
    order = srt ? sort(unique(ks)) : unique(ks)
    out = Int[]
    for k in order
        rows = [i for i in eachindex(ks) if isequal(ks[i], k)]
        if verb === :head
            append!(out, rows[1:min(n, end)])
        elseif verb === :tail
            append!(out, rows[max(end - n + 1, 1):end])
        else
            d = verb === :max
            pres = [i for i in rows if !ismissing(v[i])]
            o = sort(pres; by = i -> (v[i], d ? -i : i), rev = d)
            c = min(n, length(o))
            if ties && c > 0
                while c < length(o) && isequal(v[o[c + 1]], v[o[c]])
                    c += 1
                end
            end
            append!(out, o[1:c])
        end
    end
    out
end

@testset "grouped slice on random tables" begin
    rng = StableRNG(21)
    for srt in (true, false), rep in 1:2
        m = 300
        dm = Table(; k1 = um(Int)[Base.rand(rng) < 0.1 ? missing : Base.rand(rng, 1:6)
                                  for _ in 1:m],
                     k2 = [Base.rand(rng, ("a", "b", "c")) for _ in 1:m],
                     v = [Base.rand(rng, 1:8) for _ in 1:m], w = collect(1:m),
                     f = um(Float64)[Base.rand(rng, (NaN, missing, 1.0, 2.5, 2.5, -1.0))
                                     for _ in 1:m],
                     b = [Base.rand(rng, Bool) for _ in 1:m],
                     s = [Base.rand(rng, ("p", "q", "r", "s")) for _ in 1:m])
        for kk in ((:k1,), (:k2,), (:k1, :k2))
            gt = group_by(dm, kk...; sort = srt)
            ks = [Tuple(getproperty(dm, k)[i] for k in kk) for i in 1:m]
            # every group keeps one value that is not missing
            fcol = copy(dm.f)
            for i in ref_slice(ks, dm.v, srt, 1, :head, true)
                ismissing(fcol[i]) && (fcol[i] = 1.0)
            end
            dm2 = mutate(dm; f = fcol)
            gt = group_by(dm2, kk...; sort = srt)
            sizes, present = Dict{Any,Int}(), Dict{Any,Int}()
            for (i, k) in enumerate(ks)
                sizes[k] = get(sizes, k, 0) + 1
                present[k] = get(present, k, 0) + !ismissing(fcol[i])
            end
            for n in (1, 3, 100)
                for (f, verb) in ((slice_head, :head), (slice_tail, :tail))
                    r = f(gt; n)
                    rows = ref_slice(ks, dm.v, srt, n, verb, true)
                    @test r.w == dm.w[rows] && r isa GroupedTable
                    @test resindex(r) == freshindex(r, srt)
                end
                for c in (:v, :f, :b, :s), ties in (true, false),
                    (f, verb) in ((slice_min, :min), (slice_max, :max))
                    toofew = c === :f &&
                             any(k -> n > present[k] && present[k] < sizes[k], keys(sizes))
                    if toofew
                        @test_throws ArgumentError f(gt, c; n, with_ties = ties)
                        continue
                    end
                    r = f(gt, c; n, with_ties = ties)
                    rows = ref_slice(ks, getproperty(dm2, c), srt, n, verb, ties)
                    @test r.w == dm.w[rows] && r isa GroupedTable
                    @test resindex(r) == freshindex(r, srt)
                end
            end
            k = min(3, minimum(values(sizes)))
            r = slice(gt, 1:k)
            rows = ref_slice(ks, dm.v, srt, k, :head, true)
            @test r.w == dm.w[rows] && resindex(r) == freshindex(r, srt)
            # sampling: sizes, membership, no repeats
            n = minimum(values(sizes))
            s = slice_sample(gt; n, rng = StableRNG(rep))
            @test nrow(s) == n * length(sizes) && length(unique(s.w)) == nrow(s)
            @test resindex(s) == freshindex(s, srt)
            @test s.w == slice_sample(gt; n, rng = StableRNG(rep)).w
            sk = [Tuple(getproperty(dm, k)[i] for k in kk) for i in s.w]
            ref = ref_slice(ks, dm.v, srt, 1, :head, true)
            @test isequal(sk, [ks[i] for i in ref for _ in 1:n])
        end
    end
end

@testset "grouped arrange" begin
    r = arrange(gs, :x)
    @test r isa GroupedTable && r.x == [1, 2, 3, 4, 5] && r.g == ["a", "a", "b", "b", "b"]
    @test gf(gf(r, :index), :codes) == [1, 1, 2, 2, 2]
    @test gf(gf(r, :index), :starts) == [1, 3, 6]
    r = arrange(gs, desc(:x))                                  # groups are ignored
    @test r.x == [5, 4, 3, 2, 1] && r.g == ["b", "b", "b", "a", "a"]
    @test gf(gf(r, :index), :codes) == [2, 2, 2, 1, 1]
    @test gf(gf(r, :index), :perm) == [4, 5, 1, 2, 3]
    @test gf(gf(r, :index), :starts) == [1, 3, 6] && gf(r, :keys) == [:g]
    @test arrange(gs, :x; by_group = true).x == [1, 2, 3, 4, 5]
    @test arrange(gs, desc(:x); by_group = true).x == [2, 1, 5, 4, 3]
    @test arrange(gs, desc(:x); by_group = true).g == ["a", "a", "b", "b", "b"]
    r = arrange(gs, desc(:x); by_group = true)
    @test gf(gf(r, :index), :codes) == [1, 1, 2, 2, 2] && gf(gf(r, :index), :perm) == 1:5
    @test arrange(gs, :g, :x; by_group = true).x == [1, 2, 3, 4, 5]
    @test arrange(gs, desc(:g), :x).x == [3, 4, 5, 1, 2]
    @test gf(gf(arrange(gs, desc(:g), :x), :index), :codes) == [2, 2, 2, 1, 1]
    g2 = group_by(ts, :g; sort = false)                       # b first
    @test arrange(g2, :x; by_group = true).x == [3, 4, 5, 1, 2]
    @test arrange(g2, :x).x == [1, 2, 3, 4, 5]
    @test gf(gf(arrange(g2, :x), :index), :codes) == [2, 2, 1, 1, 1]
    @test gf(gf(arrange(g2, :x; by_group = true), :index), :codes) == [1, 1, 1, 2, 2]
    @test arrange(gs, :x; by_group = false).x == arrange(gs, :x).x
    @test msg(() -> arrange(gs; by_group = true)) == msg(() -> arrange(ts))
    @test msg(() -> arrange(gs; by_group = true)) !== nothing
    r = TableOps._arrange(gs, Tuple{Symbol,Bool}[], true)             # no keys: by group
    @test r isa GroupedTable && r.x == [1, 2, 5, 3, 4] && r.g == ["a", "a", "b", "b", "b"]
    @test gf(gf(r, :index), :codes) == [1, 1, 2, 2, 2] && resindex(r) == freshindex(r, true)
    @test TableOps._arrange(gs, Tuple{Symbol,Bool}[], false).x == ts.x
    r = TableOps._arrange(group_by(ts, :g; sort = false), Tuple{Symbol,Bool}[], true)
    @test r.x == [5, 3, 4, 1, 2]                                      # b first
    @test arrange(gs, :x; by_group = false) isa GroupedTable
    # ties stay in input order (stable)
    tt = Table(; g = ["b", "a", "b", "a", "b"], x = [1, 1, 1, 1, 1], w = 1:5)
    gt = group_by(tt, :g)
    @test arrange(gt, :x).w == [1, 2, 3, 4, 5]
    @test arrange(gt, :x; by_group = true).w == [2, 4, 1, 3, 5]
    # missing, NaN, -0.0
    gm = group_by(Table(; g = [1, 2, 1, 2, 1],
                          x = um(Float64)[NaN, missing, -0.0, 0.0, 3.0], w = 1:5), :g)
    @test arrange(gm, :x).w == [3, 4, 5, 1, 2]
    @test arrange(gm, desc(:x)).w == [1, 5, 3, 4, 2]
    @test arrange(gm, :x; by_group = true).w == [3, 5, 1, 4, 2]
    @test arrange(gm, desc(:x); by_group = true).w == [1, 5, 3, 4, 2]
    gmm = group_by(Table(; g = [1, 2], x = [missing, missing]), :g)
    @test arrange(gmm, :x).g == [1, 2] && arrange(gmm, :x; by_group = true).g == [1, 2]
    # no rows, one row, no groups
    gz = group_by(Table(; a = Int[]), :a)
    r = arrange(gz, :a)
    @test r isa GroupedTable && r.a == Int[] && gf(gf(r, :index), :ngroups) == 0
    r = arrange(gz, :a; by_group = true)
    @test r isa GroupedTable && gf(gf(r, :index), :starts) == [1]
    r = arrange(group_by(Table(; a = [1], x = [2]), :a), :x; by_group = true)
    @test r.x == [2] && gf(gf(r, :index), :codes) == [1]
    # two keys, Unicode and spaced names
    g2k = group_by(Table(; a = [2, 1, 2, 1], b = ["x", "y", "x", "x"], v = [4, 3, 2, 1]),
                   :a, :b)
    r = arrange(g2k, :v; by_group = true)
    @test r.v == [1, 3, 2, 4] && r.a == [1, 1, 2, 2] && gf(r, :keys) == [:a, :b]
    @test gf(gf(r, :index), :codes) == [1, 2, 3, 3]
    gu = group_by(Table(; 組 = ["b", "a", "b"], var"unit price" = [3, 2, 1]), :組)
    @test arrange(gu, Symbol("unit price")).組 == ["b", "a", "b"]
    @test arrange(gu, "unit price"; by_group = true).var"unit price" == [2, 1, 3]
    @test arrange(gu, desc("unit price"); by_group = true).組 == ["a", "b", "b"]
    # key renamed
    @test gf(arrange(rename(gs; k = :g), :x; by_group = true), :keys) == [:k]
    # forms, input unchanged, types
    @test same_table(check_forms_agree(arrange, gs, :x; by_group = true),
                     arrange(gs, :x; by_group = true))
    @test same_table(check_forms_agree(arrange, gs, desc(:x)), arrange(gs, desc(:x)))
    @test same_table(gs |> arrange(:x), arrange(gs, :x))
    check_grouped_input_unchanged(g -> arrange(g, :x; by_group = true), gs)
    check_grouped_input_unchanged(g -> arrange(g, desc(:x)), gs)
    check_input_unchanged(x -> arrange(group_by(x, :g), :x; by_group = true), ts)
    @test gf(gf(arrange(gs, :x), :parent), :columns)[2] !== ts.x
    check_concrete_eltypes(arrange(gs, :x; by_group = true))
    check_concrete_eltypes(arrange(gm, :x))
    @test @inferred(TableOps._arrange(gs, [(:x, false)], true)) isa GroupedTable{Table}
    @test @inferred(TableOps._arrange(gs, [(:x, true)], false)) isa GroupedTable{Table}
    # errors
    @test msg(() -> arrange(ts, :x; by_group = true)) ==
        "arrange: by_group needs a grouped table. Got by_group = true. " *
        "Use group_by first, or leave out by_group."
    @test msg(() -> arrange(gs, :zz)) == msg(() -> arrange(ts, :zz))
    @test msg(() -> arrange(gs, :zz)) !== nothing
    @test msg(() -> arrange(gs, :zz; by_group = true)) == msg(() -> arrange(ts, :zz))
    @test msg(() -> arrange(gs, :x; by_group = 1)) ==
        msg(() -> arrange(ts, :x; by_group = 1))
    @test msg(() -> arrange(gs, :x; by_group = 1)) !== nothing
    @test msg(() -> arrange(gs)) == msg(() -> arrange(ts))
    @test msg(() -> arrange(gs, 5)) == msg(() -> arrange(ts, 5))
    cx = group_by(Table(; g = [1, 1], c = [1 + 2im, 3 + 4im]), :g)
    @test msg(() -> arrange(cx, :c)) ==
        msg(() -> arrange(Table(; g = [1, 1], c = [1 + 2im, 3 + 4im]), :c))
    @test msg(() -> arrange(cx, :c)) !== nothing
    @test msg(() -> arrange(gz, :zz)) == msg(() -> arrange(Table(; a = Int[]), :zz))
    @test msg(() -> arrange(gz, :zz)) !== nothing
    @test msg(() -> gs |> arrange(:x; by_group = 1)) ==
        msg(() -> arrange(gs, :x; by_group = 1))
end

@testset "grouped arrange on random tables" begin
    rng = StableRNG(31)
    for srt in (true, false), rep in 1:3
        m = 300
        dm = Table(; k1 = um(Int)[Base.rand(rng) < 0.1 ? missing : Base.rand(rng, 1:6)
                                  for _ in 1:m],
                     k2 = [Base.rand(rng, ("a", "b", "c")) for _ in 1:m],
                     v = [Base.rand(rng, 1:8) for _ in 1:m], w = collect(1:m))
        for kk in ((:k1,), (:k2,), (:k1, :k2))
            gt = group_by(dm, kk...; sort = srt)
            ks = [Tuple(getproperty(dm, k)[i] for k in kk) for i in 1:m]
            order = srt ? sort(unique(ks)) : unique(ks)
            rank = Dict{Any,Int}(k => j for (j, k) in enumerate(order))
            codes = gf(gf(gt, :index), :codes)
            for d in (false, true)
                sgn = d ? -1 : 1
                p = sort(1:m; by = i -> (sgn * dm.v[i], i))
                r = arrange(gt, d ? desc(:v) : :v)
                @test r.w == dm.w[p] && r isa GroupedTable
                @test gf(gf(r, :index), :codes) == codes[p]
                srt && @test resindex(r) == freshindex(r, true)
                p = sort(1:m; by = i -> (rank[ks[i]], sgn * dm.v[i], i))
                r = arrange(gt, d ? desc(:v) : :v; by_group = true)
                @test r.w == dm.w[p] && r isa GroupedTable
                @test resindex(r) == freshindex(r, srt)
            end
        end
    end
end

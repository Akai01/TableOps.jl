using Test, TableOps, StableRNGs
import Tables
isdefined(@__MODULE__, :same_table) || include("checks.jl")
gf(x, f) = getfield(x, f)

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
um(T) = Union{Missing,T}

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
end

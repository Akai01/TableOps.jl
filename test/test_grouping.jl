using Test, TableOps, StableRNGs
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

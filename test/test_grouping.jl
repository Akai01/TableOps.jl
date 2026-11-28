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

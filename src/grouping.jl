"""
    GroupIndex(codes, ngroups)

Internal. `codes[i]` is the group of row `i`; `perm` lists the rows ordered by group,
ascending within a group; group `g` is `perm[starts[g]:starts[g+1]-1]`. Built by a
stable counting pass; a code outside `1:ngroups` is a `BoundsError`.
"""
struct GroupIndex
    codes::Vector{Int}
    perm::Vector{Int}
    starts::Vector{Int}
    ngroups::Int
end

# Bad codes must throw, so no @inbounds.
function GroupIndex(codes::Vector{Int}, ngroups::Int)
    starts = zeros(Int, ngroups + 1)
    for c in codes
        1 <= c <= ngroups || throw(BoundsError(starts, c))
        starts[c + 1] += 1
    end
    starts[1] = 1
    for g in 1:ngroups
        starts[g + 1] += starts[g]
    end
    next = copy(starts)
    perm = Vector{Int}(undef, length(codes))
    for (i, c) in enumerate(codes)
        perm[next[c]] = i
        next[c] += 1
    end
    GroupIndex(codes, perm, starts, ngroups)
end

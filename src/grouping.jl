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
        1 <= c <= ngroups || throw(BoundsError(1:ngroups, c))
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

const _TableInt = Union{Bool,Int8,Int16,Int32,Int64,UInt8,UInt16,UInt32,UInt64}

# Codes by first appearance; -0.0 and 0.0 are one key.
function _codes_dict(col::AbstractVector{T}) where {T}
    d = Dict{T,Int}()
    codes = Vector{Int}(undef, length(col))
    for i in eachindex(col)
        codes[i] = get!(d, _nz(col[i]), length(d) + 1)
    end
    codes, length(d)
end

# Small integer ranges index a table; missing is last.
function _codes_table(col::AbstractVector, lo::Integer, hi::Integer)
    span = Int(Int128(hi) - Int128(lo) + 1)
    base = lo % UInt
    slot = zeros(Int, span + 1)
    codes = Vector{Int}(undef, length(col))
    k = 0
    for i in eachindex(col)
        x = col[i]
        # Wrapping subtraction is exact for a small range.
        j = x === missing ? span + 1 : Int((x % UInt) - base) + 1
        c = slot[j]
        c == 0 && (c = (k += 1); slot[j] = c)
        codes[i] = c
    end
    codes, k
end

function _extent(col::AbstractVector)
    lo = typemax(Int128)
    hi = typemin(Int128)
    for x in col
        x === missing && continue
        v = Int128(x)
        v < lo && (lo = v)
        v > hi && (hi = v)
    end
    lo, hi
end

function _codes(col::AbstractVector{T})::Tuple{Vector{Int},Int} where {T}
    S = nonmissingtype(T)
    (S === Union{} || !(S <: _TableInt)) && return _codes_dict(col)
    lo, hi = _extent(col)
    lo > hi && return _codes_dict(col)
    hi - lo + 1 <= 2 * length(col) + 1024 ? _codes_table(col, lo, hi) : _codes_dict(col)
end

# Re-number raw codes in 1:span by first appearance.
function _dense(raw::Vector{Int}, span::Int)
    n = length(raw)
    out = Vector{Int}(undef, n)
    k = 0
    if span <= 2n + 1024
        slot = zeros(Int, span)
        for i in 1:n
            c = slot[raw[i]]
            c == 0 && (c = (k += 1); slot[raw[i]] = c)
            out[i] = c
        end
    else
        d = Dict{Int,Int}()
        for i in 1:n
            out[i] = get!(d, raw[i], length(d) + 1)
        end
        k = length(d)
    end
    out, k
end

function _merge(a::Vector{Int}, ka::Int, b::Vector{Int}, kb::Int)
    n = length(a)
    if ka <= typemax(Int) ÷ max(kb, 1)
        raw = Vector{Int}(undef, n)
        for i in 1:n
            raw[i] = (a[i] - 1) * kb + b[i]
        end
        return _dense(raw, ka * kb)
    end
    d = Dict{Tuple{Int,Int},Int}()
    out = Vector{Int}(undef, n)
    for i in 1:n
        out[i] = get!(d, (a[i], b[i]), length(d) + 1)
    end
    out, length(d)
end

function _sortgroups(cols::Vector{AbstractVector}, codes::Vector{Int}, k::Int,
                     firsts::Vector{Int})
    small = AbstractVector[_gather(c, firsts) for c in cols]
    o = collect(1:k)
    for c in Iterators.reverse(small)
        o = _sortpass(c, o, false)::Vector{Int}
    end
    rank = invperm(o)
    [rank[c] for c in codes], k, firsts[o]
end

"""
    encode_keys(cols; sort)

Internal. Encodes the rows of the key columns `cols` (at least one, equal lengths) as
group numbers: returns `(codes, ngroups, firsts)`, the group of each row, the number of
groups and the first row of each group. Groups are numbered by first appearance, or
with `sort = true` in the order of `arrange` (every column must then have an order).
`-0.0` and `0.0` are one key, `missing` and `NaN` one key each.
"""
function encode_keys(cols::Vector{AbstractVector}; sort::Bool)
    codes, k = _codes(cols[1])
    for j in 2:length(cols)
        c, kc = _codes(cols[j])
        codes, k = _merge(codes, k, c, kc)
    end
    firsts = Vector{Int}(undef, k)
    seen = 0
    for i in eachindex(codes)
        codes[i] > seen && (seen += 1; firsts[seen] = i)
    end
    sort ? _sortgroups(cols, codes, k, firsts) : (codes, k, firsts)
end

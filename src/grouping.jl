"""
    GroupIndex(codes, ngroups)

Not exported; part of the `grouped_reduce` contract. `codes[i]` is the group of row
`i`; `perm` lists the rows ordered by group, ascending within a group; group `g` is
`perm[starts[g]:starts[g+1]-1]`. Built by a stable counting pass; a code outside
`1:ngroups` is a `BoundsError`.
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

# A table of span slots is worth it below about 2n slots.
_tablefits(span::Integer, n::Int) = span <= 2n + 1024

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
    _tablefits(hi - lo + 1, length(col)) ? _codes_table(col, lo, hi) : _codes_dict(col)
end

# Re-number raw codes in 1:span by first appearance.
function _dense(raw::Vector{Int}, span::Int)
    n = length(raw)
    out = Vector{Int}(undef, n)
    k = 0
    if _tablefits(span, n)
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
`-0.0` and `0.0` are one key, `missing` and `NaN` one key each. A column that does not
use 1-based indexing is encoded by position, as if it were collected.
"""
function encode_keys(cols::Vector{AbstractVector}; sort::Bool)
    any(Base.has_offset_axes, cols) && (cols = AbstractVector[
        Base.has_offset_axes(c) ? collect(c) : c for c in cols])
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

# Codes of b by first appearance; p gets 0 for strangers.
function _codes2(b::AbstractVector, p::AbstractVector, mm::Bool)
    S = nonmissingtype(eltype(b))
    if S !== Union{} && S <: _TableInt
        lo, hi = _extent(b)
        lo <= hi && _tablefits(hi - lo + 1, length(b)) &&
            return _codes2_table(b, p, lo, hi, mm)
    end
    _codes2_dict(b, p, mm)
end

# A missing key is code 0 unless mm makes it a key.
function _codes2_table(b::AbstractVector, p::AbstractVector, lo::Integer, hi::Integer,
                       mm::Bool)
    span = Int(Int128(hi) - Int128(lo) + 1)
    base = lo % UInt
    slot = zeros(Int, span + 1)
    bc = Vector{Int}(undef, length(b))
    k = 0
    for i in eachindex(b)
        x = b[i]
        if x === missing && !mm
            bc[i] = 0
            continue
        end
        j = x === missing ? span + 1 : Int((x % UInt) - base) + 1
        c = slot[j]
        c == 0 && (c = (k += 1); slot[j] = c)
        bc[i] = c
    end
    pc = Vector{Int}(undef, length(p))
    for i in eachindex(p)
        x = p[i]
        if x === missing
            pc[i] = mm ? slot[span + 1] : 0
        else
            d = (x % UInt) - base
            pc[i] = d < UInt(span) ? slot[Int(d) + 1] : 0
        end
    end
    bc, pc, k
end

function _codes2_dict(b::AbstractVector{T}, p::AbstractVector, mm::Bool) where {T}
    d = Dict{T,Int}()
    bc = Vector{Int}(undef, length(b))
    for i in eachindex(b)
        x = b[i]
        bc[i] = x === missing && !mm ? 0 : get!(d, _nz(x), length(d) + 1)
    end
    pc = Vector{Int}(undef, length(p))
    for i in eachindex(p)
        x = p[i]
        pc[i] = x === missing && !mm ? 0 : get(d, _nz(x), 0)
    end
    bc, pc, length(d)
end

function _merge2(ab::Vector{Int}, ap::Vector{Int}, ka::Int, bb::Vector{Int},
                 bp::Vector{Int}, kb::Int)
    fits = ka <= typemax(Int) ÷ max(kb, 1)
    fits && _tablefits(ka * kb, length(ab)) &&
        return _merge2_table(ab, ap, bb, bp, kb, ka * kb)
    fits ? _merge2_dict(ab, ap, bb, bp, (a, b) -> (a - 1) * kb + b) :
        _merge2_dict(ab, ap, bb, bp, tuple)
end

function _merge2_table(ab::Vector{Int}, ap::Vector{Int}, bb::Vector{Int},
                       bp::Vector{Int}, kb::Int, span::Int)
    slot = zeros(Int, span)
    k = 0
    ob = Vector{Int}(undef, length(ab))
    for i in eachindex(ab)
        a, b = ab[i], bb[i]
        if a == 0 || b == 0
            ob[i] = 0
            continue
        end
        r = (a - 1) * kb + b
        c = slot[r]
        c == 0 && (c = (k += 1); slot[r] = c)
        ob[i] = c
    end
    op = Vector{Int}(undef, length(ap))
    for i in eachindex(ap)
        a, b = ap[i], bp[i]
        op[i] = a == 0 || b == 0 ? 0 : slot[(a - 1) * kb + b]
    end
    ob, op, k
end

function _merge2_dict(ab::Vector{Int}, ap::Vector{Int}, bb::Vector{Int},
                      bp::Vector{Int}, key::F) where {F}
    d = Dict{typeof(key(1, 1)),Int}()
    ob = Vector{Int}(undef, length(ab))
    for i in eachindex(ab)
        a, b = ab[i], bb[i]
        ob[i] = a == 0 || b == 0 ? 0 : get!(d, key(a, b), length(d) + 1)
    end
    op = Vector{Int}(undef, length(ap))
    for i in eachindex(ap)
        a, b = ap[i], bp[i]
        op[i] = a == 0 || b == 0 ? 0 : get(d, key(a, b), 0)
    end
    ob, op, length(d)
end

"""
    encode_keys(left, right; match_missing)

Internal. Encodes the key columns of two tables in one code space, for joins: returns
`(lcodes, rcodes, ncodes)`. `left` and `right` hold the same number of columns (at least
one), and the columns of each pair have the same element type up to `missing`. The keys of
the smaller table are numbered by first appearance (the hash table is built on that
table); a row of the other table whose key is not among them, and, unless `match_missing`,
a row with a `missing` key, has code 0. `-0.0` and `0.0` are one key, `NaN` matches `NaN`.
"""
function encode_keys(left::Vector{AbstractVector}, right::Vector{AbstractVector};
                     match_missing::Bool)
    buildright = length(right[1]) <= length(left[1])
    b, p = buildright ? (right, left) : (left, right)
    bc, pc, k = _codes2(b[1], p[1], match_missing)
    for j in 2:length(b)
        bj, pj, kj = _codes2(b[j], p[j], match_missing)
        bc, pc, k = _merge2(bc, pc, k, bj, pj, kj)
    end
    buildright ? (pc, bc, k) : (bc, pc, k)
end

"""
    GroupedTable

A table that remembers its groups, made by [`group_by`](@ref). It holds the parent
table, the group columns and a group index computed once, so a verb never encodes
the keys again. It is a Tables.jl table with the rows of the parent, in the order of
the parent.

The index lists the rows group by group, and groups are sorted by key
(`missing` last) unless `group_by(t, ...; sort = false)` keeps the order of first
appearance. Verbs treat a grouped table like this:

| Verb | Result |
|---|---|
| `select` | grouped; every group column must be kept; a key renamed in `select` follows |
| `rename` | grouped; a renamed group column is renamed in the keys |
| `relocate` | grouped |
| `pull` | the column of the parent |
| `mutate` | grouped; per group; a group column is protected; numbers combine |
| `distinct` | grouped; per group; adds the group columns to the picks, keys first |
| `where` | grouped; run per group; the rows keep the order of the parent |
| `slice*` | grouped; run per group; the rows come group by group |
| `arrange` | grouped; groups and their order kept; `by_group = true` sorts by group first |
| `summarize` | a plain `Table` with one row per group |
| `tally` | a plain `Table` with one row per group, or per group and pick |
| `group_by` | grouped; replaces the grouping |
| `ungroup`, `as_table` | the parent table |

`gt.col` returns a column of the parent, whatever the column is called; a grouped
table cannot be changed in place, and `gt.col = v` throws. Columns
are shared with the parent, so changing a key column in place afterwards makes the
grouping stale; `copy` the table before grouping if that can happen. `copy(gt)` copies
the parent's columns, the keys and the index, so it is independent of `gt`. `isequal`
and `hash` compare the keys, the group of every row (so the order of the groups) and
the parent; `==` also follows the parent's `==` and can return `missing`. A grouped
table is never equal to a plain `Table`.

`group_by` of a [`PanelTable`](@ref) gives a grouped panel: its parent is the panel, and
`select`, `rename`, `relocate`, `mutate`, `where`, `distinct` and the `slice*` verbs keep
it. `arrange` is an error, `summarize` gives a new `PanelTable` and `as_table` gives the
`Table`.

# Examples
```jldoctest
julia> using TableOps

julia> gt = group_by(Table(; g = ["b", "a", "b"], x = [1, 2, 3]), :g);

julia> gt isa GroupedTable
true

julia> nrow(gt), gt.x
(3, [1, 2, 3])
```
"""
struct GroupedTable{P<:AbstractTable} <: AbstractTable
    parent::P
    keys::Vector{Symbol}
    index::GroupIndex
end

_nokeys(verb::Symbol = :group_by) = _argerror(verb, "no columns picked",
    Text("an empty selection"), verb === :tally ?
    "Name at least one column, for example tally(t, :a); " *
    "to count all rows write tally(t)." :
    "Name at least one column, for example group_by(t, :a); " *
    "to summarize the whole table leave out group_by.")

_noorder(verb::Symbol, name::Symbol, col::AbstractVector, keys::Vector{Symbol}) =
    _argerror(verb, "a group key has no order",
        Text("$name with element type $(eltype(col))"),
        "Groups are sorted by key, and isless cannot compare these values; use " *
        (verb === :tally ?
         "t |> group_by($(join(repr.(keys), ", ")); sort = false) |> tally" :
         "sort = false") *
        " for the order of first appearance, or convert the column first.")

"""
    group_by(t, picks...; sort = true)
    group_by(picks...; sort = true)

Group the rows of `t` by the columns that `picks` pick, and return a
[`GroupedTable`](@ref). A pick is any column picker (see [`resolve`](@ref)); picks
are taken in order and a column picked twice counts once. The group index is
computed once and kept in the result.

Groups are sorted by key, as `arrange` sorts: `missing` is one group and comes last,
`NaN` is one group, and `-0.0` and `0.0` are one group. `sort = false` keeps the groups
in order of first appearance, and is the only way to group by a column whose element
type has no order (`Complex`, or an abstract type such as `Any`). A vector or tuple
cell that holds `-0.0` differs from one that holds `0.0`. Picking no column is an
error: to treat the whole table as one group, leave out `group_by`.

`group_by` on a grouped table replaces the grouping: `group_by(gt, :b)` gives the
same grouping as `group_by(ungroup(gt), :b)`. To add a key, name all of them. The
second form returns a function of a table, for use with `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; g = ["b", "a", "b"], x = [1, 2, 3]);

julia> gt = group_by(t, :g);

julia> nrow(gt), gt.x
(3, [1, 2, 3])

julia> (t |> group_by(:g; sort = false)) isa GroupedTable
true
```
"""
function group_by(x, rest...; sort = true)
    s = _checkflag(:group_by, :sort, sort)
    _istable(x) && return _group_by(_table(x, :group_by), rest, s)
    picks = _pickers(:group_by, x, rest, "pickers such as group_by(:a, :b)")
    t -> _group_by(_table(t, :group_by), picks, s)
end

group_by(; sort = true) = (_checkflag(:group_by, :sort, sort); _nokeys())

function _group_by(t::Table, picks::Tuple, sort::Bool,
                   verb::Symbol = :group_by)::GroupedTable{Table}
    names = _pickall(verb, picks, t)
    isempty(names) && _nokeys(verb)
    cols = AbstractVector[_column(t, n, verb) for n in names]
    if sort
        for (n, c) in zip(names, cols)
            _hasorder(c) || _noorder(verb, n, c, names)
        end
    end
    codes, k, _ = encode_keys(cols; sort)
    GroupedTable(t, names, GroupIndex(codes, k))
end

_group_by(gt::GroupedTable, picks::Tuple, sort::Bool, verb::Symbol = :group_by) =
    _group_by(getfield(gt, :parent), picks, sort, verb)

"""
    ungroup(gt)
    ungroup()

The parent table of the grouped table `gt`. A table that is not grouped is returned as
it is (a `Table` or a `PanelTable`; any other table becomes a `Table`), so generic code
can call `ungroup` without checking. `ungroup()` is the
pipe form: `gt |> ungroup` works too.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; g = ["b", "a", "b"], x = [1, 2, 3]);

julia> ungroup(group_by(t, :g)) === t
true

julia> (group_by(t, :g) |> ungroup) === t
true
```
"""
ungroup(x::GroupedTable) = getfield(x, :parent)
ungroup(x) = _table(x, :ungroup)
ungroup() = ungroup

# Index and keys are shared: nothing mutates them.
_rewrap(gt::GroupedTable, parent::AbstractTable, keys::Vector{Symbol}) =
    GroupedTable(parent, keys, getfield(gt, :index))

# An unpicked key follows its first rename.
function _selectkey(k::Symbol, picked::Vector{Symbol}, renames)::Symbol
    k in picked && return k
    for (new, old) in pairs(renames)
        Symbol(old) == k && return new
    end
    _argerror(:select, "a group column would be removed", k,
        "Keep it among the picks, or call ungroup first.")
end

function _select(gt::GroupedTable, picks::Tuple, renames)::GroupedTable
    parent = getfield(gt, :parent)
    p = _select(parent, picks, renames)
    picked = _pickall(:select, picks, parent)
    _rewrap(gt, p, Symbol[_selectkey(k, picked, renames) for k in getfield(gt, :keys)])
end

function _rename(gt::GroupedTable, renames)::GroupedTable
    p = _rename(getfield(gt, :parent), renames)
    moved = Dict{Symbol,Symbol}(Symbol(old) => new for (new, old) in pairs(renames))
    _rewrap(gt, p, Symbol[get(moved, k, k) for k in getfield(gt, :keys)])
end

_relocate(gt::GroupedTable, picks::Tuple, before, after)::GroupedTable =
    _rewrap(gt, _relocate(getfield(gt, :parent), picks, before, after),
            getfield(gt, :keys))

_pull(gt::GroupedTable, col)::AbstractVector = _pull(getfield(gt, :parent), col)

as_table(gt::GroupedTable) = as_table(getfield(gt, :parent))

nrow(gt::GroupedTable)::Int = nrow(getfield(gt, :parent))
ncol(gt::GroupedTable)::Int = ncol(getfield(gt, :parent))
Base.names(gt::GroupedTable) = names(getfield(gt, :parent))
Base.getproperty(gt::GroupedTable, name::Symbol) =
    _column(getfield(gt, :parent), name, :getproperty)
Base.setproperty!(gt::GroupedTable, name::Symbol, v) = _argerror(:setproperty!,
    "a GroupedTable cannot be changed in place", name,
    "Use mutate to get a new grouped table with the changed column; " *
    "to change a group column, call ungroup first.")
Base.propertynames(gt::GroupedTable, private::Bool = false) =
    propertynames(getfield(gt, :parent))

function Base.copy(gt::GroupedTable)
    ix = getfield(gt, :index)
    GroupedTable(copy(getfield(gt, :parent)), copy(getfield(gt, :keys)),
        GroupIndex(copy(ix.codes), copy(ix.perm), copy(ix.starts), ix.ngroups))
end

# Equal keys and codes: same groups in the same order.
function _samegroups(a::GroupedTable, b::GroupedTable)::Bool
    ia, ib = getfield(a, :index), getfield(b, :index)
    getfield(a, :keys) == getfield(b, :keys) && ia.ngroups == ib.ngroups &&
        ia.codes == ib.codes
end

Base.isequal(a::GroupedTable, b::GroupedTable) =
    _samegroups(a, b) && isequal(getfield(a, :parent), getfield(b, :parent))

Base.:(==)(a::GroupedTable, b::GroupedTable) =
    _samegroups(a, b) ? getfield(a, :parent) == getfield(b, :parent) : false

Base.hash(gt::GroupedTable, h::UInt) = hash(getfield(gt, :parent),
    hash(getfield(getfield(gt, :index), :codes),
        hash(getfield(gt, :keys), hash(:GroupedTable, h))))

Tables.istable(::Type{<:GroupedTable}) = true
Tables.columnaccess(::Type{<:GroupedTable}) = true
Tables.columns(gt::GroupedTable) = getfield(gt, :parent)
Tables.getcolumn(gt::GroupedTable, i::Int) = Tables.getcolumn(getfield(gt, :parent), i)
Tables.getcolumn(gt::GroupedTable, name::Symbol) =
    Tables.getcolumn(getfield(gt, :parent), name)
Tables.columnnames(gt::GroupedTable) = Tables.columnnames(getfield(gt, :parent))
Tables.schema(gt::GroupedTable) = Tables.schema(getfield(gt, :parent))

# The first row of a group is the smallest row of it.
function _grplabel(grp::Tuple{GroupedTable,Int})::String
    gt, g = grp
    ix = getfield(gt, :index)
    i = ix.perm[ix.starts[g]]
    p = getfield(gt, :parent)
    # no keys: the series of a panel with no id
    isempty(getfield(gt, :keys)) && return "(one series)"
    join(("$(_kwname(k)) = $(_fmt_value(_column(p, k, :group_by)[i]))"
          for k in getfield(gt, :keys)), ", ")
end

function _header(gt::GroupedTable)::String
    k = getfield(getfield(gt, :index), :ngroups)
    by = join((_name(n) for n in getfield(gt, :keys)), ", ")
    "GroupedTable: $k $(k == 1 ? "group" : "groups") by $by"
end

Base.show(io::IO, gt::GroupedTable) = print(io, _header(gt))

function Base.show(io::IO, m::MIME"text/plain", gt::GroupedTable)
    height, width = displaysize(io)
    println(io, get(io, :limit, false)::Bool ? _cutto(_header(gt), width) : _header(gt))
    show(IOContext(io, :displaysize => (height - 1, width)), m, getfield(gt, :parent))
end

function glimpse(io::IO, gt::GroupedTable)
    println(io, _cutto(_header(gt), displaysize(io)[2]))
    glimpse(io, getfield(gt, :parent))
end

_grp(gt, g::Int) = gt === nothing ? nothing : (gt, g)

# grp is (gt, g) inside a group, else nothing.
_ingroup(grp) = grp === nothing ? "" : " in group $(_grplabel(grp))"

function _gsorted(t::Table, gi::GroupIndex, names::Vector{Symbol},
                  verb::Symbol = :mutate)::Table
    cols = AbstractVector[_gather(_column(t, n, verb), gi.perm) for n in names]
    _newtable(names, cols)
end

# A function of the table needs every column.
function _needed(s::ColSpec, t::Table)::Vector{Symbol}
    isempty(s.inputs) || return unique(s.inputs)
    s.f isa Union{Returns,_RowsFn} ? Symbol[] : copy(getfield(t, :names))
end

# The group columns, from the first row of each group.
function _keycols(gt::GroupedTable, verb::Symbol)::Vector{AbstractVector}
    gi, base = getfield(gt, :index), getfield(gt, :parent)
    firsts = Int[gi.perm[gi.starts[g]] for g in 1:gi.ngroups]
    AbstractVector[_gather(_column(base, k, verb), firsts) for k in getfield(gt, :keys)]
end

# Shares names and lookup: no Dict per group.
function _window(st::Table, a::Int, b::Int)::Table
    cols = AbstractVector[view(c, a:b) for c in getfield(st, :columns)]
    Table(getfield(st, :names), cols, getfield(st, :lookup))
end

function _rungroup(s::ColSpec, st::Table, a::Int, b::Int, verb::Symbol)
    if isempty(s.inputs)
        s.f isa Returns && return s.f(nothing)
        s.f isa _RowsFn && return s.f(b - a + 1)
        return s.f(_window(st, a, b))
    end
    s.f(AbstractVector[view(_column(st, c, verb), a:b) for c in s.inputs]...)
end

function _fillparts(::Type{T}, parts::Vector{Vector},
                    starts::Vector{Int})::Vector{T} where {T}
    out = Vector{T}(undef, starts[end] - 1)
    for (g, p) in enumerate(parts)
        copyto!(out, starts[g], p)
    end
    out
end

# types[g] is the element type of group g's result.
function _unifytype(verb::Symbol, name::Symbol, types::Vector{Type},
                    gt::Union{GroupedTable,Nothing})::Type
    seen, at, miss = Type[], Int[], false
    for (g, T) in enumerate(types)
        miss |= Missing <: T
        U = nonmissingtype(T)
        U === Union{} || _note!(seen, at, U, g)
    end
    S = _mergetypes(seen)
    S isa Tuple && _argerror(verb, "a column mixes element types",
        Text("$name holds $(seen[S[1]])$(_ingroup(_grp(gt, at[S[1]]))) and " *
             "$(seen[S[2]])$(_ingroup(_grp(gt, at[S[2]])))"),
        "Give the column one element type, for example by converting the values.")
    S === Union{} ? Missing : miss ? Union{Missing,S} : S
end

function _unify(verb::Symbol, name::Symbol, parts::Vector{Vector},
                gt::GroupedTable)::Vector
    T = _unifytype(verb, name, Type[eltype(p) for p in parts], gt)
    F = nonmissingtype(T)
    if F <: AbstractFloat
        for (g, p) in enumerate(parts)
            _maybeint(eltype(p)) && _checkexact(verb, name, F, p, (gt, g))
        end
    end
    _fillparts(T, parts, getfield(getfield(gt, :index), :starts))
end

const _PERGROUP = " A vector is used per group; " *
    "call ungroup first to add one value per row."

# Function barrier: s has a concrete type in here.
function _mutparts(s::ColSpec, st::Table, gt::GroupedTable)::Vector{Vector}
    gi = getfield(gt, :index)
    parts = Vector{Vector}(undef, gi.ngroups)
    for g in 1:gi.ngroups
        a, b = gi.starts[g], gi.starts[g + 1] - 1
        r = _rungroup(s, st, a, b, :mutate)
        hint = s.f isa Returns && r isa AbstractVector && length(r) == nrow(gt) ?
            _PERGROUP : ""
        parts[g] = _finish(:mutate, s.name, r, b - a + 1, false, (gt, g), hint)
    end
    parts
end

_nokeychange(name::Symbol, keys::Vector{Symbol}) = name in keys && _argerror(:mutate,
    "a group column cannot be changed", name,
    "Changing it would move rows between groups; call ungroup first, " *
    "and group_by again afterwards.")

# What a picker skips, and a spec may not overwrite.
_skipcols(gt::GroupedTable) = getfield(gt, :keys)
_protect(name::Symbol, gt::GroupedTable) = _nokeychange(name, getfield(gt, :keys))

# Panels refuse a window helper over groups that mix series.
_checkwindows(gt::GroupedTable, specs::Vector{ColSpec}, verb::Symbol) = nothing

function _mutate(gt::GroupedTable, specs::Vector{ColSpec})::GroupedTable
    keys = getfield(gt, :keys)
    skip = _skipcols(gt)
    _checkwindows(gt, specs, :mutate)
    foreach(s -> _protect(s.name, gt), specs)
    gi = getfield(gt, :index)
    t = getfield(gt, :parent)
    # No groups means no rows: use the plain path.
    gi.ngroups == 0 && return _rewrap(gt, _mutate(t, specs, keys), keys)
    back = invperm(gi.perm)
    for s0 in specs
        t0 = t
        for s in _unpack(s0, t0, :mutate, skip)
            _protect(s.name, gt)
            st = _gsorted(t0, gi, _needed(s, t0))
            v = _unify(:mutate, s.name, _mutparts(s, st, gt), gt)
            t = _setcolumn(t, s.name, _gather(v, back))
        end
    end
    _rewrap(gt, t, keys)
end

# Rows of the parent that t2 holds, in t2's order.
function _regroup(gt::GroupedTable, t2::AbstractTable, rows::Vector{Int})::GroupedTable
    gi = getfield(gt, :index)
    codes = gi.codes[rows]
    seen = falses(gi.ngroups)
    for c in codes
        seen[c] = true
    end
    new = cumsum(seen)
    for i in eachindex(codes)
        codes[i] = new[codes[i]]
    end
    GroupedTable(t2, getfield(gt, :keys), GroupIndex(codes, count(seen)))
end

# Function barrier: s has a concrete type in here.
function _wheregroups!(keep::Vector{Bool}, s::ColSpec, st::Table, gt::GroupedTable,
                       k::Int)
    gi = getfield(gt, :index)
    whole = isempty(s.inputs)
    having = s.f isa _GroupCond
    for g in 1:gi.ngroups
        a, b = gi.starts[g], gi.starts[g + 1] - 1
        _andcond!(view(keep, a:b), _rungroup(s, st, a, b, :where), k, whole, (gt, g),
                  having)
    end
    keep
end

function _where(gt::GroupedTable, specs::Vector{ColSpec})::GroupedTable
    isempty(specs) && return gt
    _checkwindows(gt, specs, :where)
    gi = getfield(gt, :index)
    t = getfield(gt, :parent)
    keep = fill(true, nrow(t))
    for (k, s) in enumerate(specs)
        st = _gsorted(t, gi, _needed(s, t), :where)
        _wheregroups!(keep, s, st, gt, k)
    end
    inrow = Vector{Bool}(undef, nrow(t))
    inrow[gi.perm] = keep
    rows = findall(inrow)
    _regroup(gt, _take(t, rows), rows)
end

function _distinct(gt::GroupedTable, picks::Tuple, keep_all::Bool)::GroupedTable
    t = getfield(gt, :parent)
    names, kcols = _distinctcols(t, picks, getfield(gt, :keys))
    rows = _firstrows(kcols)
    _regroup(gt, _take(keep_all ? t : _newtable(copy(names), kcols), rows), rows)
end

# f(g, a, b) gives the local row numbers of group g.
function _pickrows(gt::GroupedTable, f)::Vector{Int}
    gi = getfield(gt, :index)
    rows = Int[]
    for g in 1:gi.ngroups
        a, b = gi.starts[g], gi.starts[g + 1] - 1
        for j in f(g, a, b)
            push!(rows, gi.perm[a + j - 1])
        end
    end
    rows
end

# A panel overrides it: the rows must stay in panel order.
_slicegroups(gt::GroupedTable, rows::Vector{Int}, verb::Symbol)::GroupedTable =
    _regroup(gt, _take(getfield(gt, :parent), rows), rows)

function _slice(gt::GroupedTable, rows::AbstractVector)::GroupedTable
    # No groups means no rows: use the plain path.
    getfield(getfield(gt, :index), :ngroups) == 0 && return _rewrap(
        gt, _slice(getfield(gt, :parent), rows), getfield(gt, :keys))
    pick(g, a, b) = (_checkrows(rows, b - a + 1, (gt, g)); rows)
    _slicegroups(gt, _pickrows(gt, pick), :slice)
end

_slice_head(gt::GroupedTable, n::Int)::GroupedTable =
    _slicegroups(gt, _pickrows(gt, (g, a, b) -> 1:min(n, b - a + 1)), :slice_head)

_slice_tail(gt::GroupedTable, n::Int)::GroupedTable =
    _slicegroups(gt, _pickrows(gt, (g, a, b) -> max(b - a + 2 - n, 1):(b - a + 1)),
                 :slice_tail)

function _slice_minmax(verb::Symbol, gt::GroupedTable, col::Symbol, n::Int, ties::Bool,
                       desc::Bool)::GroupedTable
    gi = getfield(gt, :index)
    v = _column(getfield(gt, :parent), col, verb)
    _checksortable(verb, col, v)
    sv = _gather(v, gi.perm)
    _slicegroups(gt, _pickrows(gt, (g, a, b) -> _minmax_rows(
        verb, view(sv, a:b), col, n, ties, desc, (gt, g))), verb)
end

function _toofew(gt::GroupedTable, g::Int, N::Int, shown)
    _argerror(:slice_sample, "n is larger than the number of rows",
        Text("n = $shown with $(_rows(N)) in group $(_grplabel((gt, g)))"),
        "Use a smaller n, or replace = true to sample with replacement.")
end

function _slice_sample(gt::GroupedTable, n::Int, rng, replace::Bool,
                       shown = n)::GroupedTable
    gi = getfield(gt, :index)
    # No groups means no rows: use the plain path.
    gi.ngroups == 0 && return _rewrap(gt, _slice_sample(getfield(gt, :parent), n, rng,
        replace, shown), getfield(gt, :keys))
    if !replace
        for g in 1:gi.ngroups
            N = gi.starts[g + 1] - gi.starts[g]
            n > N && _toofew(gt, g, N, shown)
        end
    end
    _slicegroups(gt, _pickrows(gt, (g, a, b) -> _sample_rows(rng, b - a + 1, n, replace)),
                 :slice_sample)
end

function _arrange(gt::GroupedTable, keys, by_group::Bool)::GroupedTable
    t = getfield(gt, :parent)
    gi = getfield(gt, :index)
    p = _arrange_rows(:arrange, t, keys)
    by_group && (p = p[GroupIndex(gi.codes[p], gi.ngroups).perm])
    _regroup(gt, _take(t, p), p)
end

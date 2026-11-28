"""
    grouped_reduce(f, col, gi)

The extension point of [`summarize`](@ref) for fast reductions. `summarize` calls it
for a specification `name = :col => f` with one input column and a bare function `f`;
a method returns either `nothing` (no fast path: `summarize` calls `f` on each group)
or a `Vector` with one value per group, in group order. For every group the value must
equal `f(v)`, where `v` holds the values of `col` in the rows of that group, in row
order, and have the type that `f(v)` has. `col` is the column of the table, not
gathered, and `gi` is the group index (`gi.codes`, `gi.perm`, `gi.starts`,
`gi.ngroups`, see `TableOps.GroupIndex`). A group is never empty, except that an
ungrouped table with no rows is one group of no rows: a method must then return what
`f` gives on an empty vector, or `nothing`. A result of the wrong length is an error.
`col` and `gi` must not be modified. The result is narrowed as the generic path
narrows it: a `Union{Missing,T}` result with no `missing` becomes a `Vector{T}`, a result
that is all `missing` becomes a `Vector{Missing}`, and an abstract element type such as
`Any` becomes the one concrete type the values have. A result that is `col` itself, or
shares its memory, is copied.

The default method returns `nothing`. A method for `f` applies only to a bare function,
never to a lambda or `each(f)`, because the type of the function selects it.

# Examples
```jldoctest
julia> using TableOps

julia> mycount(x) = length(x);

julia> TableOps.grouped_reduce(::typeof(mycount), col::AbstractVector,
                               gi::TableOps.GroupIndex) =
           [gi.starts[g + 1] - gi.starts[g] for g in 1:gi.ngroups];

julia> gt = group_by(Table(; g = ["b", "a", "b"], x = [1, 2, 3]), :g);

julia> summarize(gt; n = :x => mycount).n
2-element Vector{Int64}:
 1
 2
```
"""
grouped_reduce(f, col::AbstractVector, gi::GroupIndex) = nothing

"""
    summarize(t, specs...; name = spec, ...)
    summarize(specs...; name = spec, ...)
    summarise(t, specs...; name = spec, ...)

A [`Table`](@ref) with one row per group of `t` and one column per keyword
specification. `summarise` is the same function. The specifications are the ones of
[`mutate`](@ref) that read columns:

| Spec | Meaning |
|---|---|
| `name = :a => f` | `f(a)`, a function of the group's column |
| `name = [:a, :b] => f` | `f(a, b)` |
| `name = t -> …` | a function of the group's table |
| `name = value` | a constant, one value for every group |

Each result must be a single value: a vector of any length (also of length 1), a
table, a tuple, a set, a dictionary and `nothing` are errors, so a function that
returns one value per row belongs in [`mutate`](@ref). A column is a vector, so
`name = :col` and `name = [x]` are errors too (use `:col => first`, for example). A
column function gets `SubArray` views of a copy of the group's columns (`collect` one
if you need a `Vector`); a function of the table gets a `Table` of those views. The
results of the groups are collected into a column of the one type they have, plus
`Missing` only if some group gave `missing`; a mixture of types is an error that names
two groups. Specifications are independent: one cannot read the result of another.

The result starts with the group columns, taken from the first row of each group and
keeping the element type of the table, followed by the specifications, in the order
written, in group order (see [`group_by`](@ref)). A specification may not have the name
of a group column. A table that is not grouped is one group of all its rows, also with
no rows, so the result has one row. A grouped table with no rows has no groups and
gives a table with no rows: the group columns keep their types, and a specification
column is typed only when a fast path computed it, else it holds `Missing`. A function
that fails on the empty ungrouped table is an error that suggests an initial value,
for example `:x => (x -> maximum(x; init = 0))`.

A specification `name = :col => f` with one column and a bare function `f` first asks
[`grouped_reduce`](@ref) for a fast path, which must give the result of calling `f` on
each group.

# Examples
```jldoctest
julia> using TableOps

julia> gt = group_by(Table(; g = ["b", "a", "b"], x = [1, 2, 3]), :g);

julia> r = summarize(gt; total = :x => sum, n = t -> nrow(t));

julia> r.g, r.total, r.n
(["a", "b"], [2, 4], [1, 2])

julia> summarize(Table(; x = [1, 2, 3]); total = :x => sum).total
1-element Vector{Int64}:
 6

julia> (gt |> summarize(m = :x => (x -> sum(x) / length(x)))).m
2-element Vector{Float64}:
 2.0
 2.0
```
"""
function summarize(x, rest...; kw...)
    if _istable(x)
        _summarize(_table(x, :summarize), _specs(:summarize, rest, kw))
    else
        _ispositional(x) || _firstarg(:summarize, x, "a column specification",
            "specifications such as summarize(total = :x => sum)")
        specs = _specs(:summarize, (x, rest...), kw)
        t -> _summarize(_table(t, :summarize), specs)
    end
end

function summarize(; kw...)
    specs = _specs(:summarize, (), kw)
    isempty(specs) && _nosummaries()
    t -> _summarize(_table(t, :summarize), specs)
end

const summarise = summarize

_nosummaries() = _argerror(:summarize, "no summaries", Text("no specifications"),
    "Write name = :col => f, for example summarize(t; total = :x => sum).")

# One group of all rows, also when there are none.
_wholeindex(n::Int)::GroupIndex = GroupIndex(ones(Int, n), 1)

_values(n::Int) = "$n value$(n == 1 ? "" : "s")"

function _single(name::Symbol, r, grp)
    what = r isa AbstractVector ? "a vector of $(_values(length(r)))" :
        _istable(r) ? "a table" :
        _notvalue(r) ? "a value of type $(_fmt_value(typeof(r)))" : nothing
    what === nothing || _argerror(:summarize, "a result must be a single value per group",
        Text("$name gave $what" * _ingroup(grp)),
        "Reduce it, for example with sum or first, or use mutate to keep one value " *
        "per row.")
    r === nothing && _nothing(:summarize, name)
    r
end

_narrowmissing(v::Vector) = v
function _narrowmissing(v::Vector{T}) where {T>:Missing}
    S = nonmissingtype(T)
    S === Union{} && return v
    k = count(ismissing, v)
    k == 0 ? Vector{S}(v) : k == length(v) ? Vector{Missing}(v) : v
end

_empty_failure(s::ColSpec) = _argerror(:summarize,
    "a function failed on a table with no rows",
    Text(isempty(s.inputs) ? "$(s.name) (a function of the table)" :
         "$(s.name) on $(join(s.inputs, ", "))"),
    "Reducers such as maximum take an initial value, for example " *
    ":x => (x -> maximum(x; init = 0)); or make sure the table has rows.")

# Only the user's function is guarded, not our own checks.
function _runempty(s::ColSpec, st::Table, b::Int)
    try
        return _rungroup(s, st, 1, b, :summarize)
    catch e
        e isa Union{ArgumentError,MethodError,BoundsError} || rethrow()
    end
    _empty_failure(s)
end

# Function barrier: s has a concrete type in here.
function _sumparts(s::ColSpec, st::Table, gi::GroupIndex, gt,
                   empty::Bool = false)::Vector{Any}
    parts = Vector{Any}(undef, gi.ngroups)
    for g in 1:gi.ngroups
        a, b = gi.starts[g], gi.starts[g + 1] - 1
        r = empty ? _runempty(s, st, b) : _rungroup(s, st, a, b, :summarize)
        parts[g] = _single(s.name, r, gt === nothing ? nothing : (gt, g))
    end
    parts
end

function _fastvec(s::ColSpec, base::Table, gi::GroupIndex)
    length(s.inputs) == 1 || return nothing
    col = _column(base, s.inputs[1], :summarize)
    r = grouped_reduce(s.f, col, gi)
    r === nothing && return nothing
    length(r) == gi.ngroups || _argerror(:summarize,
        "grouped_reduce returned the wrong number of values",
        Text("$(_values(length(r))) for $(gi.ngroups) " *
             "group$(gi.ngroups == 1 ? "" : "s")"),
        "Return one value per group, or return nothing for no fast path.")
    v = _narrowmissing(_concrete(:summarize, s.name, r isa Vector ? r : Vector(r)))
    v === col || Base.mightalias(v, col) ? copy(v) : v
end

function _summaryvec(s::ColSpec, base::Table, gi::GroupIndex, gt)::Vector
    r = _fastvec(s, base, gi)
    r === nothing || return r
    st = _gsorted(base, gi, _needed(ColSpec[s], base), :summarize)
    empty = gt === nothing && nrow(base) == 0
    rs = _sumparts(s, st, gi, gt, empty)
    T = _unifytype(:summarize, s.name, Type[typeof(r) for r in rs], gt)
    Vector{T}(rs)
end

function _summarize(t::AbstractTable, specs::Vector{ColSpec})::Table
    isempty(specs) && _nosummaries()
    gt = t isa GroupedTable ? t : nothing
    base = gt === nothing ? t : getfield(gt, :parent)
    keys = gt === nothing ? Symbol[] : getfield(gt, :keys)
    gi = gt === nothing ? _wholeindex(nrow(base)) : getfield(gt, :index)
    for s in specs
        s.name in keys && _argerror(:summarize,
            "a result column has the name of a group column", s.name,
            "Give the result another name, for example total = ..., or call " *
            "ungroup first.")
    end
    firsts = isempty(keys) ? Int[] : Int[gi.perm[gi.starts[g]] for g in 1:gi.ngroups]
    names = copy(keys)
    cols = AbstractVector[_gather(_column(base, k, :summarize), firsts) for k in keys]
    for s in specs
        push!(names, s.name)
        push!(cols, _summaryvec(s, base, gi, gt))
    end
    _newtable(names, cols)
end

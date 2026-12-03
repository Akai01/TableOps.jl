"""
    grouped_reduce(f, col, gi)

The extension point of [`summarize`](@ref) for fast reductions. `summarize` calls it
for a specification `name = :col => f` with one input column and a bare function `f`;
a method returns either `nothing` (no fast path: `summarize` calls `f` on each group)
or a `Vector` with one value per group, in group order. For every group the value must
equal `f(v)`, where `v` holds the values of `col` in the rows of that group, in row
order, and have the type that `f(v)` has. `col` is the column of the table, not
gathered, and `gi` is the group index (`gi.codes`, `gi.perm`, `gi.starts`,
`gi.ngroups`, see `TableOps.GroupIndex`): `gi.codes[i]` is the group of row `i` of
`col`, and the rows of group `g`, in row order, are
`gi.perm[gi.starts[g]:gi.starts[g + 1] - 1]`. A group is never empty, except that an
ungrouped table with no rows is one group of no rows: a method must then return what
`f` gives on an empty vector, or `nothing`. A result of the wrong length is an error.
`col` and `gi` must not be modified. A result that is not a vector is an error. The
result is narrowed as the generic path narrows it: a `Union{Missing,T}` result with no
`missing` becomes a `Vector{T}`, a result that is all `missing` becomes a
`Vector{Missing}`, and an abstract element type such as `Any` becomes the one concrete
type the values have, or the type they combine to (`summarize` combines as `mutate`
does). Each value must be a single value, as the result of a function
in `summarize` must. A result that is `col` itself, or shares its memory, is copied.

The default method returns `nothing`. A method for `f` applies only to a bare function,
never to a lambda or `each(f)`, because the type of the function selects it.

The package has methods for these functions. They give the same value (`isequal`) and
the same type as calling `f` on each group:

| Function | Columns |
|---|---|
| `length`, `n_distinct` | any |
| `first`, `last` | element type without `missing` is concrete |
| `sum` | `Bool`, `Int8`–`Int64`, `UInt8`–`UInt64`; may hold `missing` |
| `minimum`, `maximum` | `Bool`, integers, `Float32`, `Float64`; may hold `missing` |

A sum of floating-point numbers has no fast path: `summarize` calls `sum` on each
group's values. So do `mean`, `var` and `std` from Statistics: the result is exactly
what that function gives.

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
grouped_reduce(f, col, gi) = nothing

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
`Missing` only if some group gave `missing`. Fixed-size numbers of different types
combine: integers to the wider integer type (a signed and an unsigned type to the
smallest signed type that holds both; `UInt128` with a signed type is an error, unless a
float is also present), floats to the wider float, and integers with floats to a float of
at least `Float64`. An integer that `Float64` cannot hold exactly (some beyond 2^53) is
an error, and any other mixture of types is an error that names two groups.
Specifications are independent: one cannot read the result of another. [`across`](@ref)
needs no name and makes one column for each picked column and function.

The result starts with the group columns, taken from the first row of each group and
keeping the element type of the table, followed by the specifications, in the order
written, in group order (see [`group_by`](@ref)). A specification may not have the name
of a group column. A table that is not grouped is one group of all its rows, also with
no rows, so the result has one row. A grouped table with no rows has no groups and
gives a table with no rows: the group columns keep their types, and a specification
column is typed only when a fast path computed it, else it holds `Missing`. A function
that fails on the empty ungrouped table is an error that suggests an initial value,
for example `:x => (x -> maximum(x; init = 0))`.

A specification `name = :col => f` with one column first asks [`grouped_reduce`](@ref)
for a fast path (`length`, `sum` of integers, `minimum`, `maximum`, `first`, `last`
and [`n_distinct`](@ref) have one), which gives the same value (`isequal`) and type as
calling `f` on each group; otherwise `f` is called on each group's values. `mean`,
`var`, `std`, `median` and `quantile` from Statistics work this way, with exact results
(TableOps does not depend on Statistics).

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

_nosummaries(viaacross::Bool = false) = _argerror(:summarize, "no summaries",
    Text(viaacross ? "an across that picks no column" : "no specifications"),
    "Write name = :col => f, for example summarize(t; total = :x => sum)." *
    (viaacross ? " Check the picker of across." : ""))

function _nodupnames(specs::Vector{ColSpec})
    seen = Set{Symbol}()
    for s in specs
        s.name in seen && _argerror(:summarize, "two results have one name", s.name,
            "Give each result its own name; across names are set with names = \"…\".")
        push!(seen, s.name)
    end
end

# One group of all rows, also when there are none.
_wholeindex(n::Int)::GroupIndex = GroupIndex(ones(Int, n), 1)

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
        parts[g] = _single(s.name, r, _grp(gt, g))
    end
    parts
end

function _notvector(s::ColSpec, r)
    _argerror(:summarize, "grouped_reduce returned something that is not a vector",
        Text("$(s.name) gave a value of type $(_fmt_value(typeof(r)))"),
        "Return a vector with one value per group, or return nothing for no fast path.")
end

# Integers must stay exact when they become floats.
function _convertall(name::Symbol, ::Type{T}, v::AbstractVector, gt)::Vector{T} where {T}
    F = nonmissingtype(T)
    if F <: AbstractFloat
        for g in eachindex(v)
            _isexact(v[g], F) || _inexact(:summarize, name, F, v[g], _grp(gt, g))
        end
    end
    Vector{T}(v)
end

# Several types: _unifytype names the two groups.
function _fastnarrow(name::Symbol, v::Vector{T}, gt) where {T}
    (T === Missing || isconcretetype(nonmissingtype(T))) && return _narrowmissing(v)
    U = _unifytype(:summarize, name, Type[typeof(x) for x in v], gt)
    _narrowmissing(_convertall(name, U, v, gt))
end

function _fastvec(s::ColSpec, col::AbstractVector, gi::GroupIndex, gt)
    r = grouped_reduce(s.f, col, gi)
    r === nothing && return nothing
    r isa AbstractVector || _notvector(s, r)
    length(r) == gi.ngroups || _argerror(:summarize,
        "grouped_reduce returned the wrong number of values",
        Text("$(_values(length(r))) for $(gi.ngroups) " *
             "group$(gi.ngroups == 1 ? "" : "s")"),
        "Return one value per group, or return nothing for no fast path.")
    v = _fastnarrow(s.name, r isa Vector ? r : Vector(r), gt)
    k = findfirst(!ismissing, v)
    k === nothing || _single(s.name, v[k], _grp(gt, k))
    v === col || Base.mightalias(v, col) ? copy(v) : v
end

# Stops at the first result of another type.
function _fill1!(f::F, col::AbstractVector, gi::GroupIndex, out::Vector{R},
                 bad::Base.RefValue{Any})::Int where {F,R}
    starts = gi.starts
    for g in 2:gi.ngroups
        r = f(view(col, starts[g]:starts[g + 1] - 1))
        r isa R || (bad[] = r; return g)
        out[g] = r::R
    end
    gi.ngroups + 1
end

_unifyparts(name::Symbol, parts::Vector{Any}, gt)::Vector =
    _convertall(name, _unifytype(:summarize, name, Type[typeof(r) for r in parts], gt),
                parts, gt)

# Barrier: f and the column have concrete types here.
function _reduce1(f::F, col::AbstractVector, gi::GroupIndex, name::Symbol,
                  gt)::Vector where {F}
    n, starts = gi.ngroups, gi.starts
    r1 = _single(name, f(view(col, 1:starts[2] - 1)), _grp(gt, 1))
    out = Vector{typeof(r1)}(undef, n)
    out[1] = r1
    bad = Ref{Any}(nothing)
    g = _fill1!(f, col, gi, out, bad)
    g > n && return out
    parts = Vector{Any}(undef, n)
    copyto!(parts, 1, out, 1, g - 1)
    parts[g] = _single(name, bad[], _grp(gt, g))
    for h in g + 1:n
        r = f(view(col, starts[h]:starts[h + 1] - 1))
        parts[h] = _single(name, r, _grp(gt, h))
    end
    _unifyparts(name, parts, gt)
end

function _summaryvec(s::ColSpec, base::Table, gi::GroupIndex, gt)::Vector
    isempty(s.inputs) && s.f isa _RowsFn{typeof(identity)} && return diff(gi.starts)
    if length(s.inputs) == 1
        col = _column(base, s.inputs[1], :summarize)
        r = _fastvec(s, col, gi, gt)
        r === nothing || return r
        isempty(gi.perm) || return _reduce1(s.f, _gather(col, gi.perm), gi, s.name, gt)
    end
    st = _gsorted(base, gi, _needed(s, base), :summarize)
    empty = gt === nothing && nrow(base) == 0
    _unifyparts(s.name, _sumparts(s, st, gi, gt, empty), gt)
end

# The time column of a panel is a key that ungroup does not remove.
_keyname(name::Symbol, tm) = name == tm ? _argerror(:summarize,
    "a result column has the name of the time column of the panel", name,
    "Give the result another name, for example total = ..., or call as_table first.") :
    _argerror(:summarize, "a result column has the name of a group column", name,
        "Give the result another name, for example total = ..., or call ungroup first.")

function _summarize(t::AbstractTable, specs::Vector{ColSpec},
                    tm::Union{Nothing,Symbol} = nothing)::Table
    isempty(specs) && _nosummaries()
    gt = t isa GroupedTable ? t : nothing
    base = gt === nothing ? t : getfield(gt, :parent)
    keys = gt === nothing ? Symbol[] : getfield(gt, :keys)
    if any(s -> s.f isa Across, specs)
        specs = reduce(vcat, (_unpack(s, base, :summarize, keys) for s in specs);
                       init = ColSpec[])
        isempty(specs) && _nosummaries(true)
        _nodupnames(specs)
    end
    gi = gt === nothing ? _wholeindex(nrow(base)) : getfield(gt, :index)
    for s in specs
        s.name in keys && _keyname(s.name, tm)
    end
    names = copy(keys)
    cols = gt === nothing ? AbstractVector[] : _keycols(gt, :summarize)
    for s in specs
        push!(names, s.name)
        push!(cols, _summaryvec(s, base, gi, gt))
    end
    _newtable(names, cols)
end

"""
    n_distinct(x, ...)

The number of distinct values of the vector `x`, or of distinct rows when there are
several vectors of one length. Values are compared as [`group_by`](@ref) compares
keys: `missing` is one value, `NaN` is one value and `-0.0` equals `0.0`, so
`n_distinct(t.x)` is the number of rows of `distinct(t, :x)`. To leave out the missing
values write `n_distinct(collect(skipmissing(x)))`. In [`summarize`](@ref) it counts
per group, for example `:x => n_distinct`.

# Examples
```jldoctest
julia> using TableOps

julia> n_distinct([1, 2, 1, missing, missing])
3

julia> n_distinct(collect(skipmissing([1, 2, 1, missing, missing])))
2

julia> n_distinct([1, 1, 2], ["a", "b", "b"])
3

julia> gt = group_by(Table(; g = [1, 1, 2], x = [5, 5, 6]), :g);

julia> summarize(gt; n = :x => n_distinct).n
2-element Vector{Int64}:
 1
 1
```
"""
function n_distinct(xs...)
    isempty(xs) && _argerror(:n_distinct, "needs at least one column",
        Text("no arguments"), "Write n_distinct(x) or n_distinct(x, y).")
    for x in xs
        x isa AbstractVector || _argerror(:n_distinct, "arguments must be vectors", x,
            "Pass columns; to skip missing values write " *
            "n_distinct(collect(skipmissing(x))).")
    end
    for x in xs
        length(x) == length(xs[1]) || _argerror(:n_distinct,
            "columns have different lengths",
            Text("$(length(xs[1])) and $(length(x)) rows"),
            "Pass vectors of the same length.")
    end
    encode_keys(AbstractVector[xs...]; sort = false)[2]
end

const _RealTypes = Union{_TableInt,Float32,Float64}

# The type of sum of a vector of S.
_sumtype(::Type{<:Union{Bool,Int8,Int16,Int32}}) = Int
_sumtype(::Type{Int64}) = Int64
_sumtype(::Type{<:Union{UInt8,UInt16,UInt32}}) = UInt
_sumtype(::Type{UInt64}) = UInt64

_hasempty(gi::GroupIndex) = any(g -> gi.starts[g] == gi.starts[g + 1], 1:gi.ngroups)

_isconcretecol(::Type{T}) where {T} =
    nonmissingtype(T) === Union{} || isconcretetype(nonmissingtype(T))

# Wrapping addition ignores order, so the sum is exact.
function _gsum(col::AbstractVector{T}, gi::GroupIndex, ::Type{R}) where {T,R}
    acc = zeros(R, gi.ngroups)
    bad = falses(gi.ngroups)
    for (i, c) in enumerate(gi.codes)
        x = col[i]
        x === missing ? (bad[c] = true) : (acc[c] += R(x))
    end
    Missing <: T ? Union{Missing,R}[bad[g] ? missing : acc[g] for g in 1:gi.ngroups] : acc
end

# Under isequal, min and max ignore the order of values.
function _gfold(op::F, col::AbstractVector{T}, gi::GroupIndex)::Vector{T} where {F,T}
    acc = Vector{T}(undef, gi.ngroups)
    for g in 1:gi.ngroups
        acc[g] = col[gi.perm[gi.starts[g]]]
    end
    for (i, c) in enumerate(gi.codes)
        acc[c] = op(acc[c], col[i])
    end
    acc
end

function _gminmax(op::F, col::AbstractVector{T}, gi::GroupIndex) where {F,T}
    S = nonmissingtype(T)
    (S === Union{} || !isconcretetype(S) || _hasempty(gi)) && return nothing
    _gfold(op, col, gi)
end

function _gdistinct(codes::Vector{Int}, k::Int, gi::GroupIndex)::Vector{Int}
    stamp = zeros(Int, k)
    out = zeros(Int, gi.ngroups)
    for g in 1:gi.ngroups, j in gi.starts[g]:gi.starts[g + 1] - 1
        c = codes[gi.perm[j]]
        stamp[c] == g || (stamp[c] = g; out[g] += 1)
    end
    out
end

grouped_reduce(::typeof(length), col::AbstractVector, gi::GroupIndex) = diff(gi.starts)

function grouped_reduce(::typeof(sum), col::AbstractVector{T},
                        gi::GroupIndex) where {T<:Union{Missing,_TableInt}}
    S = nonmissingtype(T)
    (S === Union{} || !isconcretetype(S)) && return nothing
    # An empty sum keeps a small type if missing is possible.
    Missing <: T && S !== _sumtype(S) && _hasempty(gi) && return nothing
    _gsum(col, gi, _sumtype(S))
end

grouped_reduce(::typeof(minimum), col::AbstractVector{T},
               gi::GroupIndex) where {T<:Union{Missing,_RealTypes}} = _gminmax(min, col, gi)

grouped_reduce(::typeof(maximum), col::AbstractVector{T},
               gi::GroupIndex) where {T<:Union{Missing,_RealTypes}} = _gminmax(max, col, gi)

function grouped_reduce(::typeof(first), col::AbstractVector{T},
                        gi::GroupIndex) where {T}
    (_isconcretecol(T) && !_hasempty(gi)) || return nothing
    T[col[gi.perm[gi.starts[g]]] for g in 1:gi.ngroups]
end

function grouped_reduce(::typeof(last), col::AbstractVector{T},
                        gi::GroupIndex) where {T}
    (_isconcretecol(T) && !_hasempty(gi)) || return nothing
    T[col[gi.perm[gi.starts[g + 1] - 1]] for g in 1:gi.ngroups]
end

function grouped_reduce(::typeof(n_distinct), col::AbstractVector, gi::GroupIndex)
    codes, k = _codes(col)
    _gdistinct(codes, k, gi)
end

"""
    tally(t, picks...; name = :n)
    tally(picks...; name = :n)

The number of rows for each key: a [`Table`](@ref) with the key columns picked by
`picks`, then a column `name` of counts (`Int`). Groups are sorted by key as
[`group_by`](@ref) sorts them: `missing` is one key and comes last, `NaN` is one key,
and `-0.0` and `0.0` are one key, so `tally(t, :a)` has the same keys as `distinct(t, :a)`.
`tally(t)` counts all the rows: one row, also for a table with no rows. `name` is a
`Symbol` or a `String`; a `name` equal to a key column is an error, so counting by a
column named `n` needs `name = :count`.

On a grouped table, `tally(gt)` counts the rows of each group, and `tally(gt, picks...)`
counts per group and pick (the group columns, then the picks). Without picks the result
keeps the order of the grouping; with picks it is sorted by key, whatever the order of
the grouping. The result is a plain `Table`, not grouped. A key whose element type has
no order (`Complex`) is an error: group by all the key columns with `sort = false` and
call `tally(gt)` with no picks. The second form returns a function of a table, for use
with `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; g = ["b", "a", "b"], x = [1, 2, 3]);

julia> r = tally(t, :g);

julia> r.g, r.n
(["a", "b"], [1, 2])

julia> tally(t).n
1-element Vector{Int64}:
 3

julia> (t |> group_by(:g) |> tally(:x; name = :count)).count
3-element Vector{Int64}:
 1
 1
 1
```
"""
function tally(x, rest...; name = :n)
    n = _tallyname(name)
    _istable(x) && return _tally(_table(x, :tally), rest, n)
    picks = _pickers(:tally, x, rest, "pickers such as tally(:a, :b)")
    t -> _tally(_table(t, :tally), picks, n)
end

function tally(; name = :n)
    n = _tallyname(name)
    t -> _tally(_table(t, :tally), (), n)
end

_tallyname(name) = _isname(name) ? Symbol(name) :
    _argerror(:tally, "name must be a column name", name,
              "Write name = :n or name = \"n\".")

_tally(t::Table, picks::Tuple, name::Symbol)::Table =
    isempty(picks) ? _newtable([name], AbstractVector[[nrow(t)]]) :
    _tallygroups(_group_by(t, picks, true, :tally), name)

function _tally(gt::GroupedTable, picks::Tuple, name::Symbol)::Table
    isempty(picks) && return _tallygroups(gt, name)
    t = getfield(gt, :parent)
    picked = _pickall(:tally, picks, t)
    isempty(picked) && _nokeys(:tally)
    keys = unique!(vcat(getfield(gt, :keys), picked))
    _tallygroups(_group_by(t, (keys,), true, :tally), name)
end

function _tallygroups(gt::GroupedTable, name::Symbol)::Table
    keys, gi = getfield(gt, :keys), getfield(gt, :index)
    name in keys && _argerror(:tally, "the count column has the name of a group column",
        name, "Choose another name, for example name = :count.")
    _newtable(push!(copy(keys), name), push!(_keycols(gt, :tally), diff(gi.starts)))
end

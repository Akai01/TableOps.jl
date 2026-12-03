# Bounds-checked read: rows may come from users.
function _gather(col::AbstractVector{T}, rows::AbstractVector{Int})::Vector{T} where {T}
    out = Vector{T}(undef, length(rows))
    for (k, r) in enumerate(rows)
        v = col[r]
        @inbounds out[k] = v
    end
    out
end

function _take(t::Table, rows::AbstractVector{Int})::Table
    cols = AbstractVector[_gather(c, rows) for c in getfield(t, :columns)]
    _newtable(copy(getfield(t, :names)), cols)
end

"""
    where(t, conditions...)
    where(conditions...)

Keep the rows of `t` for which every condition is `true`. A condition is a
`Bool` column name such as `:flag`, `:col => f`, `[:a, :b] => f`,
`:col => each(f)`, or a function of the table such as `t -> t.x .> 1`.

`true` keeps a row; `false` and `missing` drop it, as SQL `WHERE` does. So
`!(x == 1)` also drops the rows where `x` is `missing`. Conditions are
combined with AND, and each one sees the whole table. A condition on columns
(`:flag`, `:col => f`, `[:a, :b] => f`, `:col => each(f)`) must give one
value per row; a single value is an error, so `:x => ==(1)`, which compares
the whole column, must be written `:x => each(==(1))`. Only a function of
the table may give a single value, or a vector of length 1, for every row.
Any other length is an error, and so is a value that is not `Bool` or
`missing`. With no conditions the table is returned as it is. Otherwise the
result never shares columns with the input.

Conditions are positional; to add a column use [`mutate`](@ref). The form
`where (x)`, with a space, does not parse.

# Grouped tables

On a [`GroupedTable`](@ref) every condition is evaluated for each group, as if the
group were the table: a condition on columns gives one value per row of the group,
and a function of the table may give one value for the whole group, so
`where(gt, t -> sum(t.x) > 3)` keeps whole groups. A condition sees the whole group,
not the rows that earlier conditions kept. The rows stay in table order, the result
is grouped, and a group left with no rows is gone from it (the other groups keep
their order). A column function gets views of the group's rows; with no groups each
condition runs once on the empty columns, as on an ungrouped table. An error names
the group.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; a = [3, 1, 2], b = ["x", "y", "z"]);

julia> pull(where(t, :a => each(>(1))), :b)
2-element Vector{String}:
 "x"
 "z"

julia> pull(t |> where(tt -> tt.a .< 3), :b)
2-element Vector{String}:
 "y"
 "z"

julia> gt = group_by(Table(; g = ["b", "a", "b"], x = [1, 2, 3]), :g);

julia> pull(where(gt, tt -> sum(tt.x) > 3), :x)
2-element Vector{Int64}:
 1
 3
```
"""
function where(x, rest...; kw...)
    isempty(kw) || _wherekw(kw)
    if _istable(x)
        _where(_table(x, :where), _specs(:where, rest, (;); allow_unnamed = true))
    else
        (_ispositional(x) || x isa Function) || _firstarg(:where, x, "a condition",
            "conditions such as where(:x => each(>(1)))")
        specs = _specs(:where, (x, rest...), (;); allow_unnamed = true)
        t -> _where(_table(t, :where), specs)
    end
end

function where(; kw...)
    isempty(kw) || _wherekw(kw)
    t -> _where(_table(t, :where), ColSpec[])
end

function _wherekw(kw)
    k, v = first(kw)
    _argerror(:where, "conditions are positional, not keywords",
        Text("$k = $(_fmt_value(v))"),
        "Write a condition such as where(t, :x => each(>(1))); " *
        "to add a column use mutate.")
end

_where(t::Table, specs::Vector{ColSpec})::Table =
    isempty(specs) ? t : _take(t, _where_rows(t, specs))

function _where_rows(t::Table, specs::Vector{ColSpec})::Vector{Int}
    keep = trues(nrow(t))
    for (k, s) in enumerate(specs)
        _andcond!(keep, _run(s, t, :where), k, isempty(s.inputs))
    end
    findall(keep)
end

# A condition that may give one value per group (HAVING).
struct _GroupCond{F} <: Function
    f::F
end
(c::_GroupCond)(args...) = c.f(args...)

# The call into _and! is the barrier for the typed loop.
function _andcond!(keep::AbstractVector{Bool}, r, k::Int, whole::Bool, grp = nothing,
                   having::Bool = false)
    n = length(keep)
    if r isa AbstractVector
        length(r) == n && return _and!(keep, r, k, grp)
        length(r) == 1 || _badcondlength(k, length(r), n, whole, grp, having)
        whole || having || _onepercol(k, r[1], n, grp)
        r = r[1]
    else
        whole || having || _onepercol(k, r, n, grp)
    end
    r === true && return keep
    (r === false || r === missing) && return fill!(keep, false)
    _notbool(k, r, nothing, grp)
end

function _and!(keep::AbstractVector{Bool}, r::AbstractVector, k::Int, grp = nothing)
    for i in eachindex(keep)
        x = r[i]
        x === true && continue
        (x === false || x === missing) ? (keep[i] = false) : _notbool(k, x, i, grp)
    end
    keep
end

function _notbool(k::Int, x, i::Union{Int,Nothing}, grp = nothing)
    at = i === nothing ? _ingroup(grp) :
        " in row $i" * (grp === nothing ? "" : " of group $(_grplabel(grp))")
    _argerror(:where, "a condition must give true, false or missing",
        Text("condition $k gave $(_fmt_value(x)) of type $(typeof(x))$at"),
        "Return Bool values, for example :x => each(>(1)).")
end

_onepercol(k::Int, x, n::Int, grp = nothing) = _argerror(:where,
    "a condition on columns must give one value per row",
    Text("condition $k gave $(_fmt_value(x)) for $n $(n == 1 ? "row" : "rows")" *
         _ingroup(grp)),
    "Write :x => each(f) to test each value, or a function of the table " *
    "such as t -> … for one value for the whole $(grp === nothing ? "table" : "group").")

_badcondlength(k::Int, m::Int, n::Int, whole::Bool, grp = nothing,
               having::Bool = false) = _argerror(:where,
    "a condition has the wrong length",
    Text("condition $k has $m rows, the " *
         (grp === nothing ? "table" : "group $(_grplabel(grp))") * " has $n"),
    whole ? "Return one true or false per row, or a single one for every row." :
        having ? "Return one value per row, one value for the whole group, or use " *
            ":x => each(f)." : "Return one value per row, or use :x => each(f).")

struct Desc
    name::Symbol
end
Base.show(io::IO, d::Desc) = print(io, "desc(", repr(d.name), ")")

"""
    desc(name)

Mark the sort key `name` (a `Symbol` or `String`) as descending, for use in
[`arrange`](@ref).

# Examples
```jldoctest
julia> using TableOps

julia> desc(:a)
desc(:a)
```
"""
desc(x::Union{Symbol,AbstractString}) = Desc(Symbol(x))
desc(x) = _argerror(:desc, "needs a column name", x, "Write desc(:a).")

_checkflag(verb::Symbol, name::Symbol, x) = x isa Bool ? x : _argerror(verb,
    "$name must be true or false", x, "Write $name = true or $name = false.")

_iskey(x) = x isa Union{Symbol,AbstractString,Desc}

function _sortkeys(keys::Tuple)::Vector{Tuple{Symbol,Bool}}
    isempty(keys) && _argerror(:arrange, "no sort keys", Text("no keys"),
        "Name at least one column, for example arrange(t, :a) or arrange(t, desc(:a)).")
    Tuple{Symbol,Bool}[k isa Desc ? (k.name, true) : _iskey(k) ? (Symbol(k), false) :
        _argerror(:arrange, "not a sort key", k, "Use a column name such as :a, or " *
            "desc(:a); give each key as its own argument.") for k in keys]
end

"""
    arrange(t, keys...; by_group = false)
    arrange(keys...; by_group = false)

Sort the rows of `t` by one or more keys. A key is a column name (`:a` or
`"a"`) for ascending order, or `desc(:a)` for descending order. The sort is
stable: rows that tie keep their input order, and later keys break ties of
earlier ones.

`missing` comes last in both directions. `NaN` comes after `Inf` in ascending
order and first in descending order. `-0.0` and `0.0` are the same key, so they
tie. Strings sort by Unicode code point, not by locale, and `false` comes
before `true`. Each key column needs one element type, apart from `missing`,
that `isless` can compare, such as numbers, strings, symbols or dates.

`by_group = true` is for grouped tables and is an error on a plain `Table`. The
result never shares columns with the input.

# Grouped tables

On a [`GroupedTable`](@ref) the whole table is sorted and the groups are ignored, and
the result stays grouped: the groups and their order are kept. With `by_group = true`
the rows are ordered by group first, in group order, and by the keys within each group
(stable, as above).

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; a = [3, 1, 2], b = ["x", "y", "z"]);

julia> pull(arrange(t, desc(:a)), :b)
3-element Vector{String}:
 "x"
 "z"
 "y"

julia> pull(t |> arrange(:a), :b)
3-element Vector{String}:
 "y"
 "z"
 "x"
```
"""
function arrange(x, rest...; by_group = false)
    g = _checkflag(:arrange, :by_group, by_group)
    _istable(x) && return _arrange(_table(x, :arrange), _sortkeys(rest), g)
    _iskey(x) || _firstarg(:arrange, x, "a sort key", "keys such as arrange(:a, desc(:b))")
    keys = _sortkeys((x, rest...))
    t -> _arrange(_table(t, :arrange), keys, g)
end

arrange(; by_group = false) = (_checkflag(:arrange, :by_group, by_group); _sortkeys(()))

function _arrange(t::Table, keys, by_group::Bool)::Table
    by_group && _argerror(:arrange, "by_group needs a grouped table",
        Text("by_group = true"), "Use group_by first, or leave out by_group.")
    _take(t, _arrange_rows(:arrange, t, keys))
end

function _arrange_rows(verb::Symbol, t::Table, keys)::Vector{Int}
    for (name, _) in keys
        _checksortable(verb, name, _column(t, name, verb))
    end
    p = collect(1:nrow(t))
    for (name, d) in Iterators.reverse(keys)
        p = _sortpass(_column(t, name, verb), p, d)
    end
    p
end

function _hasorder(col::AbstractVector)
    S = nonmissingtype(eltype(col))
    S === Union{} || (isconcretetype(S) && hasmethod(isless, Tuple{S,S}))
end

function _checksortable(verb::Symbol, name::Symbol, col::AbstractVector)
    _hasorder(col) ||
        _argerror(verb, "a sort key has no order",
            Text("$name with element type $(eltype(col))"),
            "Sort keys need one element type that isless can compare, such as " *
            "numbers, strings or dates; convert the column first.")
end

_nz(x) = x
_nz(x::AbstractFloat) = iszero(x) ? zero(x) : x
_nz(z::Complex{<:AbstractFloat}) = complex(_nz(real(z)), _nz(imag(z)))
_sortkey(col::AbstractVector) = col
_sortkey(col::AbstractVector{<:Union{Missing,AbstractFloat}}) = map(_nz, col)

# Missing keys are set aside so that they stay last.
_sortpass(col::AbstractVector{Missing}, p::Vector{Int}, rev::Bool) = p
function _sortpass(col::AbstractVector{T}, p::Vector{Int}, rev::Bool) where {T}
    g = _gather(_sortkey(col), p)
    T === nonmissingtype(T) && return p[sortperm(g; rev)]
    present = findall(!ismissing, g)
    vals = collect(skipmissing(g))
    vcat(p[present[sortperm(vals; rev)]], p[findall(ismissing, g)])
end

"""
    distinct(t, picks...; keep_all = false)
    distinct(picks...; keep_all = false)

Keep the first row of each distinct key, in the original order. The key is
the columns that `picks` pick (any column picker, see [`resolve`](@ref)); with
no picks it is every column. The result has the picked columns in pick order;
with `keep_all = true` it has every column of `t`, taken from the first row
of each key.

Keys are equal when they are `isequal` (so `missing` is one value and `NaN`
equals `NaN`), with one addition: `-0.0` equals `0.0`, also inside a `Complex` key,
and the value of the first row is kept. A vector or tuple cell holding `-0.0`
differs from one holding `0.0`. A pick that picks no column is an error, because a
table without columns has no rows. The result never shares columns with the input.

On a [`GroupedTable`](@ref) the group columns are added to the picks, first and in
key order (a group column that is picked appears once, at its key position), so each
group is made distinct on its own; with no picks all columns are used, in their order.
The first row of each key stays, in the original order, and the result is grouped.

# Examples
```jldoctest
julia> using TableOps

julia> d = Table(; a = [1, 2, 1], b = ["x", "y", "x"]);

julia> pull(distinct(d, :a), :a)
2-element Vector{Int64}:
 1
 2

julia> nrow(d |> distinct())
2

julia> gt = group_by(Table(; g = ["a", "a", "b"], v = [1, 1, 1]), :g);

julia> pull(distinct(gt, :v), :g)
2-element Vector{String}:
 "a"
 "b"
```
"""
function distinct(x, rest...; keep_all = false)
    k = _checkflag(:distinct, :keep_all, keep_all)
    _istable(x) && return _distinct(_table(x, :distinct), rest, k)
    picks = _pickers(:distinct, x, rest, "pickers such as distinct(:a, :b)")
    t -> _distinct(_table(t, :distinct), picks, k)
end

function distinct(; keep_all = false)
    k = _checkflag(:distinct, :keep_all, keep_all)
    t -> _distinct(_table(t, :distinct), (), k)
end

function _distinct(t::Table, picks::Tuple, keep_all::Bool)::Table
    isempty(picks) && ncol(t) == 0 && return _take(t, Int[])
    names, kcols = _distinctcols(t, picks)
    _take(keep_all ? t : _newtable(copy(names), kcols), _firstrows(kcols))
end

function _distinctcols(t::Table, picks::Tuple, keys::Vector{Symbol} = Symbol[])
    names = isempty(picks) ? getfield(t, :names) : _pickall(:distinct, picks, t)
    isempty(names) && _argerror(:distinct, "no columns picked", Text("an empty selection"),
        "Name at least one column, or call distinct(t) for all of them.")
    isempty(picks) || isempty(keys) || (names = vcat(keys, setdiff(names, keys)))
    names, AbstractVector[_column(t, n, :distinct) for n in names]
end

_firstrows(cols::Vector{AbstractVector}) = encode_keys(cols; sort = false)[3]

_isrowno(x) = x isa Integer && !(x isa Bool)

# Wide integers stay as given for the range error.
function _rownumbers(rows)
    _isrowno(rows) && return [rows]
    ok = rows isa AbstractVector && !(eltype(rows) <: Bool) &&
        (eltype(rows) <: Integer && !(Bool <: eltype(rows)) || all(_isrowno, rows))
    ok || _argerror(:slice, "row numbers must be integers", rows,
        "Pass integers such as slice(t, 2:3) or slice(t, [1, 3]); " *
        "use where to keep rows by a Bool condition.")
    rows
end

# Mixed integer types compare exactly, with no conversion.
function _checkrows(rows::AbstractVector, N::Int, grp = nothing)
    isempty(rows) && return
    lo, hi = extrema(rows)
    1 <= lo && hi <= N && return
    _badrow(rows, N, grp)
end

# findfirst fails on ranges whose length overflows Int.
function _badrow(rows::AbstractVector, N::Int, grp = nothing)
    for r in rows
        (r < 1 || r > N) || continue
        grp === nothing && _argerror(:slice, "row number out of range", r,
            N == 0 ? "The table has no rows." :
                "The table has $(_rows(N)), numbered 1 to $N.")
        _argerror(:slice, "row number out of range", Text(_fmt_value(r) * _ingroup(grp)),
            "The group has $(_rows(N)), numbered 1 to $N.")
    end
end

_asint(rows::Union{AbstractUnitRange{Int},Vector{Int}}) = rows
_asint(rows::AbstractVector) = Vector{Int}(rows)

function _slice(t::Table, rows::AbstractVector)::Table
    _checkrows(rows, nrow(t))
    _take(t, _asint(rows))
end

"""
    slice(t, rows)
    slice(rows)

Keep the rows of `t` with the given row numbers. `rows` is one integer, a
range or a vector of integers (any integer type, but not `Bool`). The rows come
in the order given and duplicates are kept, so `slice(t, [3, 1, 1])` returns
row 3, then row 1 twice. A number outside `1:nrow(t)` (zero, negative or too
large) is an error that shows the first bad number and the valid range. There
are no negative numbers to drop rows, and a `Bool` vector is an error: to keep
rows by a condition use [`where`](@ref).

In the pipe form the row numbers are checked when `slice(rows)` is called and
their range when the result is applied to a table. The result never shares
columns with the input.

# Grouped tables

On a [`GroupedTable`](@ref) the row numbers count within each group, as if the group
were the table, so `slice(gt, 1)` keeps the first row of every group. The rows come
group by group, in group order, each group in the order given, and the result is
grouped. A number outside a group's rows is an error that names the group; to take at
most `n` rows of each group use [`slice_head`](@ref).

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; a = [3, 1, 2], b = ["x", "y", "z"]);

julia> pull(slice(t, [3, 1]), :b)
2-element Vector{String}:
 "z"
 "x"

julia> pull(t |> slice(2:3), :b)
2-element Vector{String}:
 "y"
 "z"
```
"""
slice(t, rows) = _slice(_table(t, :slice), _rownumbers(rows))
function slice(rows)
    r = copy(_rownumbers(rows))
    t -> _slice(_table(t, :slice), r)
end
slice() = _argerror(:slice, "rows are required", Text("no rows"),
    "Write slice(t, 2:3), or t |> slice(2:3).")

function _checkn(verb::Symbol, n)
    n === nothing && _argerror(verb, "n is required", Text("no n"),
        "Write, for example, n = 3.")
    n isa Integer && !(n isa Bool) && n >= 0 || _argerror(verb,
        "n must be a whole number of 0 or more", n, "Write, for example, n = 3.")
    Int(min(n, typemax(Int)))
end

"""
    slice_head(t; n)
    slice_head(; n)

Keep the first `n` rows of `t`, in their order. `n` is a whole number of 0 or
more (any integer type, but not `Bool`) and is required. `n = 0` gives no rows
and keeps the column types; an `n` larger than the number of rows returns all
rows. The result never shares columns with the input.

# Grouped tables

On a [`GroupedTable`](@ref) the first `n` rows of each group are kept, so a group with
fewer rows keeps all of them. The rows come group by group, in group order, each group
in its original order, and the result is grouped.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; a = [3, 1, 2], b = ["x", "y", "z"]);

julia> pull(slice_head(t; n = 2), :b)
2-element Vector{String}:
 "x"
 "y"

julia> pull(t |> slice_head(; n = 1), :b)
1-element Vector{String}:
 "x"
```
"""
function slice_head(t; n = nothing)
    k = _checkn(:slice_head, n)
    _slice_head(_table(t, :slice_head), k)
end
function slice_head(; n = nothing)
    k = _checkn(:slice_head, n)
    t -> _slice_head(_table(t, :slice_head), k)
end
_slice_head(t::Table, n::Int) = _take(t, 1:min(n, nrow(t)))

"""
    slice_tail(t; n)
    slice_tail(; n)

Keep the last `n` rows of `t`, in their original order (not reversed). `n` is
a whole number of 0 or more (any integer type, but not `Bool`) and is
required. `n = 0` gives no rows and keeps the column types; an `n` larger than
the number of rows returns all rows. The result never shares columns with the
input.

# Grouped tables

On a [`GroupedTable`](@ref) the last `n` rows of each group are kept, so a group with
fewer rows keeps all of them. The rows come group by group, in group order, each group
in its original order, and the result is grouped.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; a = [3, 1, 2], b = ["x", "y", "z"]);

julia> pull(slice_tail(t; n = 2), :b)
2-element Vector{String}:
 "y"
 "z"

julia> pull(t |> slice_tail(; n = 1), :b)
1-element Vector{String}:
 "z"
```
"""
function slice_tail(t; n = nothing)
    k = _checkn(:slice_tail, n)
    _slice_tail(_table(t, :slice_tail), k)
end
function slice_tail(; n = nothing)
    k = _checkn(:slice_tail, n)
    t -> _slice_tail(_table(t, :slice_tail), k)
end
function _slice_tail(t::Table, n::Int)
    N = nrow(t)
    _take(t, N - min(n, N) + 1:N)
end

function _minmaxargs(verb::Symbol, col, n, ties)
    col isa Union{Symbol,AbstractString} || _argerror(verb, "needs a column name", col,
        "Write $verb(t, :x; n = 3).")
    n === nothing && _argerror(verb, "n must be a whole number of 0 or more", n,
        "Write, for example, n = 3.")
    Symbol(col), _checkn(verb, n), _checkflag(verb, :with_ties, ties)
end

"""
    slice_min(t, col; n = 1, with_ties = true)
    slice_min(col; n = 1, with_ties = true)

Keep the `n` rows of `t` with the smallest values of the column `col`, in
ranked order, smallest first. Rows with equal values keep their input order.
The ranking is the order of [`arrange`](@ref): `NaN` is the largest value, and
`-0.0` and `0.0` are the same value.

With `with_ties = true` (the default) every row tied with the `n`-th value is
kept, so the result can have more than `n` rows; with `with_ties = false` it
has exactly `n`. `n` is a whole number of 0 or more (any integer type, but not
`Bool`) and defaults to 1; when the column has no `missing`, an `n` larger than
the number of rows returns all rows. `n = 0` gives no rows and keeps the column
types.

`missing` is last in the ranking and is never selected. If the column has
`missing` values and `n` is larger than the number of other values, that is an
error that shows both numbers; drop the `missing` rows first with
[`where`](@ref), or lower `n`. The column needs one element type, apart from
`missing`, that `isless` can compare. The result never shares columns with the
input.

# Grouped tables

On a [`GroupedTable`](@ref) each group is ranked on its own, as if it were the table:
the `n` rows with the smallest values of each group are kept, with `with_ties` applied
per group. The rows come group by group, in group order, each group in ranked order,
and the result is grouped. The error for too few values that are not `missing` names
the group.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; a = [3, 1, 2], b = ["x", "y", "z"]);

julia> pull(slice_min(t, :a), :b)
1-element Vector{String}:
 "y"

julia> pull(t |> slice_min(:a; n = 2), :b)
2-element Vector{String}:
 "y"
 "z"
```
"""
function slice_min(t, col; n = 1, with_ties = true)
    c, k, w = _minmaxargs(:slice_min, col, n, with_ties)
    _slice_minmax(:slice_min, _table(t, :slice_min), c, k, w, false)
end
function slice_min(col; n = 1, with_ties = true)
    c, k, w = _minmaxargs(:slice_min, col, n, with_ties)
    t -> _slice_minmax(:slice_min, _table(t, :slice_min), c, k, w, false)
end
slice_min(; n = 1, with_ties = true) = _argerror(:slice_min,
    "a column is required", Text("no column"),
    "Write slice_min(t, :a), or t |> slice_min(:a).")

"""
    slice_max(t, col; n = 1, with_ties = true)
    slice_max(col; n = 1, with_ties = true)

Keep the `n` rows of `t` with the largest values of the column `col`, in
ranked order, largest first. Rows with equal values keep their input order.
The ranking is the order of [`arrange`](@ref) read backwards: `NaN` is the
largest value, so it comes first, and `-0.0` and `0.0` are the same value.

With `with_ties = true` (the default) every row tied with the `n`-th value is
kept, so the result can have more than `n` rows; with `with_ties = false` it
has exactly `n`. `n` is a whole number of 0 or more (any integer type, but not
`Bool`) and defaults to 1; when the column has no `missing`, an `n` larger than
the number of rows returns all rows. `n = 0` gives no rows and keeps the column
types.

`missing` is last in the ranking and is never selected. If the column has
`missing` values and `n` is larger than the number of other values, that is an
error that shows both numbers; drop the `missing` rows first with
[`where`](@ref), or lower `n`. The column needs one element type, apart from
`missing`, that `isless` can compare. The result never shares columns with the
input.

# Grouped tables

On a [`GroupedTable`](@ref) each group is ranked on its own, as if it were the table:
the `n` rows with the largest values of each group are kept, with `with_ties` applied
per group. The rows come group by group, in group order, each group in ranked order,
and the result is grouped. The error for too few values that are not `missing` names
the group.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; a = [3, 1, 2], b = ["x", "y", "z"]);

julia> pull(slice_max(t, :a; n = 2), :b)
2-element Vector{String}:
 "x"
 "z"

julia> pull(t |> slice_max(:a), :b)
1-element Vector{String}:
 "x"
```
"""
function slice_max(t, col; n = 1, with_ties = true)
    c, k, w = _minmaxargs(:slice_max, col, n, with_ties)
    _slice_minmax(:slice_max, _table(t, :slice_max), c, k, w, true)
end
function slice_max(col; n = 1, with_ties = true)
    c, k, w = _minmaxargs(:slice_max, col, n, with_ties)
    t -> _slice_minmax(:slice_max, _table(t, :slice_max), c, k, w, true)
end
slice_max(; n = 1, with_ties = true) = _argerror(:slice_max,
    "a column is required", Text("no column"),
    "Write slice_max(t, :a), or t |> slice_max(:a).")

_slice_minmax(verb::Symbol, t::Table, col::Symbol, n::Int, ties::Bool, desc::Bool) =
    _take(t, _minmax_rows(verb, t, col, n, ties, desc))

function _minmax_rows(verb::Symbol, t::Table, col::Symbol, n::Int, ties::Bool,
                      desc::Bool)::Vector{Int}
    v = _column(t, col, verb)
    _checksortable(verb, col, v)
    _minmax_rows(verb, v, col, n, ties, desc)
end

# v may be a view of a group; grp is (gt, g) inside a group.
function _minmax_rows(verb::Symbol, v::AbstractVector, col::Symbol, n::Int, ties::Bool,
                      desc::Bool, grp = nothing)::Vector{Int}
    N = length(v)
    m = count(!ismissing, v)
    n > m && m < N && (grp === nothing ?
        _argerror(verb, "too few values that are not missing",
            Text("$col has $m of them, n = $n"),
            "Use n = $m or less, or drop the missing rows first with " *
            "where(t, $(repr(col)) => each(!ismissing)).") :
        _argerror(verb, "too few values that are not missing",
            Text("$col has $m of them$(_ingroup(grp)), n = $n"),
            "Use a smaller n, or drop the missing rows first with " *
            "where(gt, $(repr(col)) => each(!ismissing))."))
    k = min(n, m)
    k == 0 && return Int[]
    o = _sortpass(v, collect(1:N), desc)::Vector{Int}
    ties && (k = _extend_ties(_sortkey(v), o, k, m))
    o[1:k]
end

# The call is the barrier for the typed loop.
function _extend_ties(key::AbstractVector, o::Vector{Int}, k::Int, m::Int)
    edge = key[o[k]]
    while k < m && isequal(key[o[k + 1]], edge)
        k += 1
    end
    k
end

const _rngfix = "Pass a random number generator, for example " *
    "rng = StableRNG(1) from StableRNGs.jl or rng = Xoshiro(1) from Random."

# The type of rng is left open: the package cannot name it.
function _sampleargs(n, rng, replace)::Tuple{Int,Any,Bool}
    k = _checkn(:slice_sample, n)
    rng === nothing && _argerror(:slice_sample,
        "rng is required so that a sample can be reproduced", Text("no rng"), _rngfix)
    hasmethod(Base.rand, Tuple{typeof(rng),UnitRange{Int}}) || _argerror(:slice_sample,
        "rng must be a random number generator", rng, _rngfix)
    rep = _checkflag(:slice_sample, :replace, replace)
    # A sample larger than the memory cannot be held.
    rep && k > Sys.total_memory() ÷ sizeof(Int) && _argerror(:slice_sample,
        "n is too large to hold the sample", Text("n = $n"), "Use a smaller n.")
    k, rng, rep
end

"""
    slice_sample(t; n, rng, replace = false)
    slice_sample(; n, rng, replace = false)

Keep `n` rows of `t` chosen at random, in the order they were drawn. `n` is a
whole number of 0 or more (any integer type, but not `Bool`) and is required.
`rng` is required too, so that a sample can always be reproduced: pass a
generator such as `StableRNG(1)` from StableRNGs.jl or `Xoshiro(1)` from
Random. The generator is advanced by the call.

Without replacement (the default) every row is drawn at most once, using a
partial shuffle of the row numbers, and `n` may not exceed the number of rows;
a larger `n` is an error, so that a sample is never quietly smaller than
asked. With `replace = true` each row is drawn independently, so a row can come
back and `n` may exceed the number of rows, but an `n` too large for
the machine's memory is an error. A table with no rows
can only be sampled with `n = 0`, which gives no rows and keeps the column
types.

The same seed gives the same sample on one Julia version and one generator; the
sample is not promised to be the same across generators. In the pipe form the
returned function holds `rng`, so each call draws a new sample. The result never
shares columns with the input.

Without replacement every ordered sample of `n` rows is equally likely. The
sample uses memory proportional to the number of rows.

# Grouped tables

On a [`GroupedTable`](@ref) `n` rows are drawn from each group, group by group in group
order, with the one `rng` advancing from group to group. The rows come in the order
drawn within each group and the result is grouped. Without replacement a group with
fewer than `n` rows is an error that names the group, and nothing is drawn; use
`replace = true` or a smaller `n`.

# Panels

On a [`PanelTable`](@ref) the sampled rows come back in panel order, not in the order
drawn, and `replace = true` is an error whenever a row is drawn twice, because a panel
holds each (id, time) pair once; sample `as_table(p)` for a sample with repeats.

# Examples
The usual call (the sample depends on the generator):

```julia
using TableOps, StableRNGs
t = Table(; a = [3, 1, 2], b = ["x", "y", "z"])
slice_sample(t; n = 2, rng = StableRNG(1))
```

Any value with a `rand(rng, 1:i)` method works as `rng`. This toy generator
always draws the first number, which gives a fixed result:

```jldoctest
julia> using TableOps

julia> struct FirstRNG end

julia> Base.rand(::FirstRNG, r::UnitRange{Int}) = first(r);

julia> t = Table(; a = [3, 1, 2], b = ["x", "y", "z"]);

julia> pull(slice_sample(t; n = 2, rng = FirstRNG()), :b)
2-element Vector{String}:
 "x"
 "z"

julia> pull(t |> slice_sample(; n = 3, rng = FirstRNG(), replace = true), :b)
3-element Vector{String}:
 "x"
 "x"
 "x"
```
"""
function slice_sample(t; n = nothing, rng = nothing, replace = false)
    k, r, rep = _sampleargs(n, rng, replace)
    _slice_sample(_table(t, :slice_sample), k, r, rep, n)
end
function slice_sample(; n = nothing, rng = nothing, replace = false)
    k, r, rep = _sampleargs(n, rng, replace)
    t -> _slice_sample(_table(t, :slice_sample), k, r, rep, n)
end

# shown is the n as the user gave it, for the messages.
_slice_sample(t::Table, n::Int, rng, replace::Bool, shown = n)::Table =
    _take(t, _samplerows(t, n, rng, replace, shown))

function _samplerows(t::Table, n::Int, rng, replace::Bool, shown)::Vector{Int}
    N = nrow(t)
    n > 0 && N == 0 && _argerror(:slice_sample,
        "cannot sample from a table with no rows", Text("n = $shown with 0 rows"),
        "Use n = 0.")
    !replace && n > N && _argerror(:slice_sample,
        "n is larger than the number of rows", Text("n = $shown with $(_rows(N))"),
        "Use n = $N or less, or replace = true to sample with replacement.")
    _sample_rows(rng, N, n, replace)
end

# Partial Durstenfeld shuffle: the first n steps.
function _sample_rows(rng, N::Int, n::Int, replace::Bool)::Vector{Int}
    replace && return Int[Base.rand(rng, 1:N) for _ in 1:n]
    a = collect(1:N)
    for i in N:-1:max(N - n + 1, 2)
        j = Base.rand(rng, 1:i)
        a[i], a[j] = a[j], a[i]
    end
    reverse(a[N - n + 1:N])
end

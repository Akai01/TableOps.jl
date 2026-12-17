# Combining tables: stacking, binding and set operations.

# The column called name in t, or nothing.
function _colornot(t::Table, name::Symbol)::Union{AbstractVector,Nothing}
    i = get(getfield(t, :lookup), name, 0)
    i == 0 ? nothing : getfield(t, :columns)[i]
end

# Zero-column tables carry no rows and no columns.
_live(ts::Vector{Table}) = Int[i for i in eachindex(ts) if ncol(ts[i]) > 0]

# The names in order of first appearance.
function _stacknames(ts::Vector{Table})::Vector{Symbol}
    names, seen = Symbol[], Set{Symbol}()
    for t in ts, n in getfield(t, :names)
        n in seen || (push!(names, n); push!(seen, n))
    end
    names
end

# One type for a column: the types decide, not the values.
function _stacktype(verb::Symbol, name::Symbol, cols::Vector, pos::Vector{Int})::Type
    seen, at, miss = Type[], Int[], false
    for (k, c) in enumerate(cols)
        c === nothing && (miss = true; continue)
        miss |= Missing <: eltype(c)
        U = nonmissingtype(eltype(c))
        U === Union{} || _note!(seen, at, U, pos[k])
    end
    S = _mergetypes(seen)
    S isa Tuple && _argerror(verb, "a column has types that do not combine",
        Text("$name holds $(seen[S[1]]) in table $(at[S[1]]) and " *
             "$(seen[S[2]]) in table $(at[S[2]])"),
        "Numbers combine with numbers and text with text; any other mix is an " *
        "error. Convert the column in one table first, for example with mutate.")
    S === Union{} ? Missing : miss ? Union{Missing,S} : S
end

function _stackexact(verb::Symbol, name::Symbol, ::Type{F}, cols::Vector,
                     pos::Vector{Int}) where {F}
    for (k, c) in enumerate(cols)
        (c === nothing || !_maybeint(eltype(c))) && continue
        for x in c
            _isexact(x, F) || _argerror(verb, "an integer has no exact $F value",
                Text("$name holds $x in table $(pos[k])"),
                "Convert the column to $F or to integers yourself. $F holds every " *
                "integer up to 2^$(precision(F)).")
        end
    end
end

# Function barrier: concrete types in here.
function _stackcol(::Type{R}, cols::Vector, lens::Vector{Int}, n::Int)::Vector{R} where {R}
    out = Vector{R}(undef, n)
    at = 1
    for (c, len) in zip(cols, lens)
        _putcol!(out, at, c, len)
        at += len
    end
    out
end

function _putcol!(out::Vector, at::Int, ::Nothing, len::Int)
    for i in at:at + len - 1
        out[i] = missing
    end
end

_putcol!(out::Vector, at::Int, c::AbstractVector, len::Int) = copyto!(out, at, c, 1, len)

# The columns of ts stacked by name; absent ones: missing.
function _stack(verb::Symbol, ts::Vector{Table}, pos::Vector{Int},
                names::Vector{Symbol})::Vector{AbstractVector}
    lens = Int[nrow(t) for t in ts]
    n = sum(lens; init = 0)
    out = AbstractVector[]
    for name in names
        cols = Union{AbstractVector,Nothing}[_colornot(t, name) for t in ts]
        R = _stacktype(verb, name, cols, pos)
        F = nonmissingtype(R)
        F <: AbstractFloat && _stackexact(verb, name, F, cols, pos)
        push!(out, _stackcol(R, cols, lens, n))
    end
    out
end

function _idcol(labels::Vector{String}, lens::Vector{Int})::Vector{String}
    out = Vector{String}(undef, sum(lens; init = 0))
    at = 1
    for (l, n) in zip(labels, lens)
        fill!(view(out, at:at + n - 1), l)
        at += n
    end
    out
end

function _dupstring(xs::Vector{String})::Union{String,Nothing}
    seen = Set{String}()
    for x in xs
        x in seen && return x
        push!(seen, x)
    end
    nothing
end

function _sourceid(verb::Symbol, id, named)::Union{Symbol,Nothing}
    if id === nothing
        isempty(named) || _argerror(verb, "table names need an id column",
            Text(join(keys(named), ", ")), "Write id = :source to record the names, " *
            "or give the tables without names.")
        return nothing
    end
    _isname(id) || _argerror(verb, "id must be a column name", id,
        "Write id = :source, or leave it out.")
    Symbol(id)
end

_nogroup(verb::Symbol, k::Int) = _argerror(verb,
    "the result does not keep the groups", Text("table $k is a grouped table"),
    "Call ungroup first, combine, and call group_by again after.")

_kind(::Table) = "a Table"
_kind(p::PanelTable) = "a panel (id = $(getfield(p, :id)), " *
    "time = $(repr(getfield(p, :time))))"

# Panels bind only to panels with the same id and time.
function _panelkey(verb::Symbol, tabs::Vector{AbstractTable}, live::Vector{Int})
    p1 = findfirst(k -> tabs[k] isa PanelTable, live)
    p1 === nothing && return nothing
    first = tabs[live[p1]]
    id, tm = getfield(first, :id), getfield(first, :time)
    for k in live
        t = tabs[k]
        t isa PanelTable && getfield(t, :id) == id && getfield(t, :time) == tm && continue
        _argerror(verb, "panels can only be bound to panels with the same id and time",
            Text("table $k is $(_kind(t)), table $(live[p1]) is $(_kind(first))"),
            "Bind panels with the same id and time, or call as_table on the panels " *
            "first to get a plain table.")
    end
    id, tm
end

function _bindrows(verb::Symbol, tabs::Vector{AbstractTable}, labels::Vector{String},
                   id::Union{Symbol,Nothing})
    for (k, t) in enumerate(tabs)
        t isa GroupedTable && _nogroup(verb, k)
    end
    ts = Table[_base(t) for t in tabs]
    live = _live(ts)
    pk = _panelkey(verb, tabs, live)
    names = _stacknames(ts[live])
    if id !== nothing
        id in names && _argerror(verb, "the id column has the name of a column", id,
            "Choose another name, for example id = :source, or rename the column first.")
        d = _dupstring(labels)
        d === nothing || _argerror(verb, "two tables have the same source label", d,
            "Give the tables other names, or none.")
    end
    cols = _stack(verb, ts[live], live, names)
    if id !== nothing
        pushfirst!(names, id)
        pushfirst!(cols, _idcol(labels[live], Int[nrow(t) for t in ts[live]]))
    end
    t = _newtable(names, cols)
    pk === nothing ? t : _sortpanel(t, pk[1], pk[2], verb)
end

function _tableargs(verb::Symbol, ts::Tuple, named, lead::Int)
    tabs = AbstractTable[_table(t, verb) for t in ts]
    labels = String[string(lead + i) for i in eachindex(ts)]
    for (k, v) in pairs(named)
        _istable(v) || _argerror(verb, "an option that is not known, or a value that " *
            "is not a table", Text("$k = $(_fmt_value(v))"),
            "The only option is id; give a table as name = table.")
        push!(tabs, _table(v, verb))
        push!(labels, String(k))
    end
    tabs, labels
end

"""
    bind_rows(x, y, more...; id = nothing, name = table, ...)
    bind_rows(y; id = nothing, name = table, ...)

Stack the rows of tables, one table after the other (`UNION ALL` in SQL). Columns are
matched by name, not by position. The result has the columns of all the tables in the order
they first appear (the columns of the first table, then each new name), and a table that
lacks a column gives `missing` there, so the column holds `Union{Missing,T}`. The type comes
from the types of the columns and never from the values, so a table with no rows still
counts. Columns that two tables share combine as in [`mutate`](@ref): numbers by the combine
rule (`Int` with `Float64` is `Float64`, an integer without an exact `Float64` is an
error), text types (`String`, `SubString`, the strings of CSV.jl) as `String`; a column
that is all `missing` takes the type of the others; any other mix, such as `Int` with
`String`, is an error that names the column, both types and the tables.

`id = :source` adds a first column of `String`s that names the table of each row: its
position (`"1"`, `"2"`, …), or its name when the table is given as `name = table`. An `id`
that is already a column is an error, and so are table names without an `id`. A table can
not be called `id`.

With one table argument the result is a function of a table, for `|>`: `x |> bind_rows(y)`
binds `x` (position 1) and `y` (position 2). With no table it is an error. To bind a
collection `parts`, splat it: `bind_rows(parts...)`; with one element that is the pipe
form and returns a function, so check `length(parts)` first.

Tables with no columns are skipped. A [`GroupedTable`](@ref) is an error (call
[`ungroup`](@ref) first). [`PanelTable`](@ref)s with the same id and time give a panel, with
its rows in the order of a panel and an error naming the pair if the (id, time) of two rows
are equal; a panel with a plain table, or panels with other id or time columns, is an
error. The result is a new table whose columns are new vectors.

# Examples
```jldoctest
julia> using TableOps

julia> a = Table(; x = [1, 2], y = ["p", "q"]); b = Table(; y = ["r"], z = [2.5]);

julia> r = bind_rows(a, b; id = :src);

julia> names(r)
4-element Vector{Symbol}:
 :src
 :x
 :y
 :z

julia> r.x
3-element Vector{Union{Missing, Int64}}:
 1
 2
  missing

julia> (a |> bind_rows(second = b; id = :src)).src
3-element Vector{String}:
 "1"
 "1"
 "second"
```
"""
function bind_rows(ts...; id = nothing, named...)
    verb = :bind_rows
    n = length(ts) + length(named)
    n == 0 && _argerror(verb, "no tables given", Text("no tables"),
        "Write bind_rows(x, y), or x |> bind_rows(y).")
    tabs, labels = _tableargs(verb, ts, named, Int(n == 1))
    nid = _sourceid(verb, id, named)
    n == 1 && return x -> _bindrows(verb, AbstractTable[_table(x, verb); tabs],
        String["1"; labels], nid)
    _bindrows(verb, tabs, labels, nid)
end

_bindwrap(::Table, t::Table) = t
_bindwrap(gt::GroupedTable, t::Table) = _rewrap(gt, t, getfield(gt, :keys))

_panelof(::Table) = nothing
_panelof(p::PanelTable) = p
_panelof(gt::GroupedTable) = _panelof(getfield(gt, :parent))

# A panel's rows are sorted, so positions may not match.
function _nopanel(verb::Symbol, tabs::Vector{AbstractTable})
    for (k, t) in enumerate(tabs)
        p = _panelof(t)
        p === nothing && continue
        by = "[" * join(repr.(Symbol[getfield(p, :id); getfield(p, :time)]), ", ") * "]"
        _argerror(verb, "rows are paired by position, but a panel keeps its rows " *
            "sorted by id and time, so the rows of another table may not line up",
            Text("table $k is $(_kind(p))"),
            "Match rows by key with left_join(p, t; by = $by), or call as_table(p) " *
            "first when the rows are known to line up.")
    end
end

function _bindcols(verb::Symbol, tabs::Vector{AbstractTable})
    _nopanel(verb, tabs)
    ts = Table[_base(t) for t in tabs]
    live = _live(ts)
    allequal(nrow(ts[i]) for i in live) || _argerror(verb,
        "the tables have different numbers of rows",
        Text(join(("table $i has $(_rows(nrow(ts[i])))" for i in live), ", ")),
        "Rows are paired by position, never recycled or padded. Match rows by a key " *
        "with a join, or repeat one value with mutate.")
    names, cols, seen = Symbol[], AbstractVector[], Dict{Symbol,Int}()
    for i in live
        for (n, c) in zip(getfield(ts[i], :names), getfield(ts[i], :columns))
            j = get(seen, n, 0)
            j == 0 || _argerror(verb, "a column name is in two tables",
                Text("$n is in tables $j and $i"),
                "Rename one first, for example rename(t, new_name = $(repr(n))), or " *
                "leave it out with select.")
            seen[n] = i
            push!(names, n)
            push!(cols, c)
        end
    end
    _bindwrap(tabs[1], _newtable(names, cols))
end

"""
    bind_cols(x, y, more...)
    bind_cols(y)

Put the columns of tables side by side: the columns of `x`, then those of `y`, and so on.
Rows are paired by position, so every table must have the same number of rows; a table
with one row is not repeated and a shorter one is not padded. The error shows the number
of rows of each table, and says to use a join to match rows by a key. A column name that two
tables share is an error naming both (rename one first); nothing is renamed for you.

The columns are shared with the inputs, not copied. The result has the type of `x`: a
[`Table`](@ref), or a [`GroupedTable`](@ref), which keeps its groups. Later tables are
used as plain tables. A table with no columns is skipped. With one table argument the
result is a function of a table, for `|>`: `x |> bind_cols(y)`.

A [`PanelTable`](@ref) among the arguments, grouped or not, is an error: a panel keeps its
rows sorted by id and time, so the rows of another table may not line up with them. Match
the rows by key with [`left_join`](@ref) on the id and time columns, or call
[`as_table`](@ref) first when the rows are known to line up.

# Examples
```jldoctest
julia> using TableOps

julia> r = bind_cols(Table(; a = [1, 2]), Table(; b = ["x", "y"]), (c = [true, false],));

julia> names(r)
3-element Vector{Symbol}:
 :a
 :b
 :c

julia> r.b
2-element Vector{String}:
 "x"
 "y"
```
"""
function bind_cols(x, y, rest...)
    tabs = AbstractTable[_table(t, :bind_cols) for t in (x, y, rest...)]
    _bindcols(:bind_cols, tabs)
end

function bind_cols(y)
    yt = _table(y, :bind_cols)
    x -> _bindcols(:bind_cols, AbstractTable[_table(x, :bind_cols), yt])
end

bind_cols() = _argerror(:bind_cols, "no tables given", Text("no tables"),
    "Write bind_cols(x, y), or x |> bind_cols(y).")

_setbase(verb::Symbol, k::Int, t::Table) = t
_setbase(verb::Symbol, k::Int, p::PanelTable) = getfield(p, :table)
_setbase(verb::Symbol, k::Int, gt::GroupedTable) = _nogroup(verb, k)

function _setnames(verb::Symbol, an::Vector{Symbol}, bn::Vector{Symbol})
    only1, only2 = setdiff(an, bn), setdiff(bn, an)
    parts = String[]
    isempty(only1) || push!(parts, "only in table 1: " * join(repr.(only1), ", "))
    isempty(only2) || push!(parts, "only in table 2: " * join(repr.(only2), ", "))
    _argerror(verb, "the tables have different columns", Text(join(parts, "; ")),
        "Set operations compare whole rows by column name. Give both tables the same " *
        "columns, for example with select or rename.")
end

# The groups come by first appearance, the rows of a first.
function _setpick(kind::Symbol, codes::Vector{Int}, firsts::Vector{Int}, na::Int)
    kind === :union && return firsts
    inb = falses(length(firsts))
    for i in na + 1:length(codes)
        inb[codes[i]] = true
    end
    keep = kind === :intersect
    Int[f for (g, f) in enumerate(firsts) if f <= na && inb[g] == keep]
end

function _setop(verb::Symbol, x::AbstractTable, y)
    a, b = _setbase(verb, 1, x), _setbase(verb, 2, _table(y, verb))
    an, bn = getfield(a, :names), getfield(b, :names)
    issetequal(an, bn) || _setnames(verb, an, bn)
    isempty(an) && return _newtable(Symbol[], AbstractVector[])
    cols = _stack(verb, Table[a, b], [1, 2], an)
    codes, _, firsts = encode_keys(cols; sort = false)
    rows = _setpick(verb, codes, firsts, nrow(a))
    _newtable(copy(an), AbstractVector[_gather(c, rows) for c in cols])
end

_setmany(verb::Symbol) = _argerror(verb, "a set operation takes two tables",
    Text("more than two"), "Chain them: $verb($verb(x, y), z).")

_setone(verb::Symbol) = _argerror(verb, "a set operation takes two tables",
    Text("one table"), "Write $verb(x, y); set operations have no pipe form.")

"""
    union(x, y)

The distinct rows of the tables `x` and `y` together (`UNION` in SQL; [`bind_rows`](@ref)
is `UNION ALL` and keeps every row). `x` is a TableOps table and `y` any Tables.jl table;
`∪` is `union` and `∩` is `intersect`. [`intersect`](@ref) and [`setdiff`](@ref) are the
other two set operations; the three have no pipe form, because Julia's own functions of
these names already mean something for one argument.

The tables must have the same column names, in any order; otherwise the error lists the
columns only one table has. The result has the columns in the order of `x`. The two columns
of a name combine as in [`bind_rows`](@ref), so the result has the types of
`bind_rows(x, y)` whatever the rows are: numbers by the combine rule, text types as
`String`, and a column that can hold `missing` in either table can in the result.

Rows are compared whole, as `isequal` compares values: `missing` equals `missing`, `NaN`
equals `NaN`, and `-0.0` equals `0.0` (the row keeps the value of its first occurrence).
A row that occurs several times in one table counts once. The result lists each distinct row
once, in the order of first appearance, the rows of `x` before the rows of `y`.

A [`PanelTable`](@ref) is used as a table and the result is a plain [`Table`](@ref). A
[`GroupedTable`](@ref) is an error (call [`ungroup`](@ref) first). One table, or more than
two, is an error: write `union(union(x, y), z)`.

# Examples
```jldoctest
julia> using TableOps

julia> x = Table(; k = [1, 2, 2, missing], s = ["a", "b", "b", "c"]);

julia> y = Table(; s = ["c", "d", "a"], k = [missing, 4, 1]);

julia> r = union(x, y); (r.k, r.s)
(Union{Missing, Int64}[1, 2, missing, 4], ["a", "b", "c", "d"])

julia> r = intersect(x, y); (r.k, r.s)
(Union{Missing, Int64}[1, missing], ["a", "c"])

julia> r = setdiff(x, y); (r.k, r.s)
(Union{Missing, Int64}[2], ["b"])
```
"""
Base.union(x::AbstractTable, y) = _setop(:union, x, y)
Base.union(x::AbstractTable) = _setone(:union)
Base.union(x::AbstractTable, y, z, more...) = _setmany(:union)

"""
    intersect(x, y)

The distinct rows of `x`, a TableOps table, that are also rows of `y`, any Tables.jl table
(`INTERSECT` in SQL), in the order of `x`. Rows, columns, types, panels and groups are as in
[`union`](@ref); the result has the types of `bind_rows(x, y)`.

# Examples
```jldoctest
julia> using TableOps

julia> x = Table(; a = [1, 1, 2, 3]); y = Table(; a = [3, 1]);

julia> intersect(x, y).a
2-element Vector{Int64}:
 1
 3
```
"""
Base.intersect(x::AbstractTable, y) = _setop(:intersect, x, y)
Base.intersect(x::AbstractTable) = _setone(:intersect)
Base.intersect(x::AbstractTable, y, z, more...) = _setmany(:intersect)

"""
    setdiff(x, y)

The distinct rows of `x`, a TableOps table, that are not rows of `y`, any Tables.jl table
(`EXCEPT` in SQL), in the order of `x`. Rows, columns, types, panels and groups are as in
[`union`](@ref); the result has the types of `bind_rows(x, y)`, so a column that can hold
`missing` in `y` can in the result.

# Examples
```jldoctest
julia> using TableOps

julia> x = Table(; a = [1, 1, 2, 3]); y = Table(; a = [3]);

julia> setdiff(x, y).a
2-element Vector{Int64}:
 1
 2
```
"""
Base.setdiff(x::AbstractTable, y) = _setop(:setdiff, x, y)
Base.setdiff(x::AbstractTable) = _setone(:setdiff)
Base.setdiff(x::AbstractTable, y, z, more...) = _setmany(:setdiff)

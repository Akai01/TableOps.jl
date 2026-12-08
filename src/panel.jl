# Panel tables: a Table with id columns and a time column.
"""
    PanelTable(x; id = Symbol[], time)

A table of several time series: the Tables.jl table `x`, the `id` columns that tell the
series apart (a name or a vector of names; none means a single series) and the `time`
column. The rows are sorted by id, in the order of [`group_by`](@ref), then by time. `x` is
not changed: an input that is already in that order keeps its columns (they are shared, as
in [`Table`](@ref)), otherwise every column is copied once.

Construction is an error if a pair (id, time) occurs twice (the message shows the
first, with both row numbers), if `time` holds `missing` or `NaN`, if an id column holds
`missing`, if an id column has no order, or if `time` is not a number or a date: `Int`,
`Float64`, `Date` and `DateTime` are times; text, `Bool`, `Symbol` and `Char` are not.
TableOps does not depend on Dates, a time needs only `isless`. `-0.0` and `0.0` are one
time. Gaps are allowed and nothing fills them automatically: see [`has_gaps`](@ref) and
[`fill_gaps`](@ref).

A panel shares its columns like a `Table`, so changing an id or time column in place (in
`x`, or through `p.col[i] = …`) leaves the series index of the panel stale; change them
with `mutate`, or call `copy` first.

An ungrouped panel runs every `mutate` and `where` specification once per series, in time
order, so `lag`, `cumsum` and any function you write see one series at a time and never
cross series (to compute across series, call [`as_table`](@ref) first). The verbs treat a
panel like this:

| Verb | Result |
|---|---|
| `select` | panel; id and time must be kept; `new = :id` renames them |
| `rename`, `relocate` | panel; a renamed id or time column is renamed in it |
| `pull` | the column |
| `mutate` | panel; per series; id and time cannot be changed |
| `where` | panel; per series; a series with no rows left disappears |
| `slice*`, `distinct` | panel; the whole panel (per group if grouped); panel order |
| `arrange` | an error: a panel is sorted by id, then time |
| `group_by` | grouped panel; see the window rule below |
| `summarize` | a panel with a row per group and time point; id = the groups |
| `tally`, `as_table` | a plain `Table` |
| `fill_gaps` | a panel with a row for each missing point of the regular grid |

`slice_min` and the other `slice*` verbs return the chosen rows in panel order, not ranked
or shuffled, and a repeated row (`slice(p, [1, 1])`, `slice_sample` with `replace = true`
whenever a row is drawn twice) is an error, as a panel holds each (id, time) pair once;
sort `as_table(p)` for another order. `distinct` must keep the id and time columns, or
write `keep_all = true`.

`group_by(p, :region)` groups by a column that is not the id: `mutate`, `where` and
`summarize` then run per group, and a window helper ([`window_function`](@ref) is `true`:
`lag`, `lead` and the `rolling_*` functions, the helpers that depend on the order of the
rows) over a group that holds several series is an error, because a lag or a rolling
window must not cross series. A rank depends on
the values only, so `group_by(p, :date)` and `min_rank` is a cross-sectional rank and
runs. The check sees a helper written as `:x => lag` (also `lag ∘ f` and
`Base.Fix2(lag, 1)`), a helper that a macro expression calls
(`@mutate(g, d = x - lag(x))`, also a function interpolated as `\$f` or piped,
`x |> lag`) or passes as a value (`map(lag, ...)`, `lag ∘ f`, a local alias
`h = lag`), and a helper of an `across`; a function of your own, even if it calls `lag`,
is not seen and runs, and neither is a lambda given as a spec function or to `across`
(`across(x, v -> lag(v))`; a lambda inside a macro expression is seen) or a helper
stored inside a container in a variable (`fs = (lag,); fs[1](x)`). Group by the id
columns as well, or summarize to the new level first.
`summarize` of a panel summarizes per group and per time point, so `summarize(p, total =
:x => sum)` gives the total of each time point over all series; write `as_table(p) |>
group_by(:store) |> summarize(...)` for one row per series. Its window check uses those
groups, so a `lag` over the series of one time point is an error.

[`panel_id`](@ref), [`panel_time`](@ref), [`nseries`](@ref) and [`series_ids`](@ref) read
a panel.

# Examples
```jldoctest
julia> using TableOps

julia> sales = (store = ["B", "A", "A", "B"], date = [2, 2, 1, 1],
                revenue = [20.0, 30.0, 10.0, 5.0]);

julia> p = PanelTable(sales; id = :store, time = :date)
PanelTable: 2 series by store, time date
4×3 Table
 store    date  revenue
 String  Int64  Float64
 ──────────────────────
 A           1     10.0
 A           2     30.0
 B           1      5.0
 B           2     20.0

julia> mutate(p; prev = :revenue => lag).prev
4-element Vector{Union{Missing, Float64}}:
   missing
 10.0
   missing
  5.0

julia> summarize(p; total = :revenue => sum)
PanelTable: 1 series, time date
2×2 Table
  date    total
 Int64  Float64
 ──────────────
     1     15.0
     2     50.0
```
"""
struct PanelTable <: AbstractTable
    table::Table
    id::Vector{Symbol}
    time::Symbol
    series::GroupIndex
end

# A time is a number or a date, never text.
const _NOTIME = Union{Bool,AbstractString,AbstractChar,Symbol}

function _idnames(x)::Vector{Symbol}
    x isa Union{Symbol,AbstractString} && return Symbol[Symbol(x)]
    x isa AbstractVector && all(_isname, x) && return Symbol[Symbol(n) for n in x]
    _argerror(:PanelTable, "id must be a column name or a vector of names", x,
        "Write id = :store or id = [:store, :region]; leave it out for one series.")
end

function _timename(x)::Symbol
    x === nothing && _argerror(:PanelTable, "time is required", Text("no time"),
        "Write PanelTable(t; id = :store, time = :date).")
    _isname(x) || _argerror(:PanelTable, "time must be one column name", x,
        "Write time = :date.")
    Symbol(x)
end

function _checknames(t::Table, ids::Vector{Symbol}, tm::Symbol)
    names = getfield(t, :names)
    for n in ids
        n in names || _notfound(:PanelTable, n, names)
    end
    tm in names || _notfound(:PanelTable, tm, names)
    d = _dupname(ids)
    d === nothing || _argerror(:PanelTable, "an id column is named twice", d,
        "Name each id column once.")
    tm in ids && _argerror(:PanelTable, "a column cannot be both id and time", tm,
        "Choose another time column, or take it out of id.")
end

function _checktime(col::AbstractVector, tm::Symbol)
    S = nonmissingtype(eltype(col))
    (S === Union{} || S <: _NOTIME || !_hasorder(col)) && _argerror(:PanelTable,
        "the time column does not hold times", Text("$tm with element type $(eltype(col))"),
        "Use numbers or dates (Int, Float64, Date, DateTime); parse text into dates first.")
    i = findfirst(x -> ismissing(x) || (x isa AbstractFloat && isnan(x)), col)
    i === nothing || _argerror(:PanelTable,
        "the time column holds a value that is not a time",
        Text("$tm is $(_fmt_value(col[i])) in row $i"),
        "Drop or fix that row first, for example where(t, :$tm => each(" *
        (ismissing(col[i]) ? "!ismissing" : "!isnan") * ")).")
end

function _checkid(col::AbstractVector, n::Symbol)
    what = Text("$n with element type $(eltype(col))")
    nonmissingtype(eltype(col)) === Union{} && _missingid(n, what, "holds only missing")
    _hasorder(col) || _argerror(:PanelTable, "an id column has no order", what,
        "Id columns are sorted, so isless must compare their values; " *
        "give the column one element type first.")
    i = findfirst(ismissing, col)
    i === nothing || _missingid(n, Text("$n is missing in row $i"), "holds missing",
        nonmissingtype(eltype(col)))
end

_idfill(::Type) = "<an id value>"
_idfill(::Type{<:Number}) = "0"
_idfill(::Type{Bool}) = "false"
_idfill(::Type{<:AbstractString}) = "\"unknown\""
_idfill(::Type{Union{}}) = "\"unknown\""

_missingid(n::Symbol, got::Text, what::String, S::Type = Union{}) = _argerror(:PanelTable,
    "an id column $what", got,
    "A series with no id would merge unrelated rows; drop those rows first, " *
    "for example where(t, :$n => each(!ismissing)), or give them an id, for " *
    "example mutate(t, $(_kwname(n)) = :$n => each(x -> coalesce(x, $(_idfill(S))))).")

function _rowlabel(t::Table, names::Vector{Symbol}, i::Int)::String
    join(("$(_kwname(n)) = $(_fmt_value(_column(t, n, :PanelTable)[i]))"
          for n in names), ", ")
end

# Strictly increasing by series, then time: sorted, unique.
function _increasing(codes::Vector{Int}, tk::AbstractVector)::Bool
    for i in 2:length(codes)
        c, d = codes[i - 1], codes[i]
        (c < d || (c == d && isless(tk[i - 1], tk[i]))) || return false
    end
    true
end

function _nodups(t::Table, ids::Vector{Symbol}, tm::Symbol, rows::Vector{Int},
                 codes::Vector{Int}, tk::AbstractVector, verb::Symbol = :PanelTable)
    for j in 2:length(rows)
        a, b = rows[j - 1], rows[j]
        (codes[a] == codes[b] && isequal(tk[a], tk[b])) || continue
        _argerror(verb, "an (id, time) pair is not unique",
            Text("$(_rowlabel(t, vcat(ids, tm), b)) in rows $(min(a, b)) and $(max(a, b))"),
            verb === :PanelTable ?
            "Give each pair one row: drop the repeats, or combine them first, for " *
            "example with group_by and summarize." :
            "Rows are numbered across the tables, the first table first. Drop the " *
            "repeats from one table, or call as_table on the panels.")
    end
end

function _sortpanel(t::Table, ids::Vector{Symbol}, tm::Symbol,
                    verb::Symbol = :PanelTable)::PanelTable
    n = nrow(t)
    idcols = AbstractVector[_column(t, k, :PanelTable) for k in ids]
    tcol = _column(t, tm, :PanelTable)
    for (k, c) in zip(ids, idcols)
        _checkid(c, k)
    end
    _checktime(tcol, tm)
    codes, k = isempty(idcols) ? (ones(Int, n), min(n, 1)) :
        Base.front(encode_keys(idcols; sort = true))
    tk = _sortkey(tcol)
    _increasing(codes, tk) && return PanelTable(t, copy(ids), tm, GroupIndex(codes, k))
    o = _sortpass(tcol, collect(1:n), false)::Vector{Int}
    gi = GroupIndex(codes[o], k)
    rows = o[gi.perm]
    _nodups(t, ids, tm, rows, codes, tk, verb)
    cols = AbstractVector[_gather(c, rows) for c in getfield(t, :columns)]
    PanelTable(_newtable(copy(getfield(t, :names)), cols), copy(ids), tm,
        GroupIndex(codes[rows], k))
end

function PanelTable(x; id = Symbol[], time = nothing)
    _istable(x) || _notatable(:PanelTable, x)
    ids = _idnames(id)
    tm = _timename(time)
    t = x isa Table ? x : Table(x)
    _checknames(t, ids, tm)
    _sortpanel(t, ids, tm)
end

_notpanel(verb::Symbol, x) = _argerror(verb, "needs a PanelTable", typeof(x),
    "Make one with PanelTable(t; id = :store, time = :date).")

"""
    panel_id(p)

The names of the id columns of the panel `p`, as a new `Vector{Symbol}`; empty for a panel
of one series. A grouped panel gives the names of the panel it holds. Anything else is an
error.

# Examples
```jldoctest
julia> using TableOps

julia> p = PanelTable((s = ["a", "b"], t = [1, 1]); id = :s, time = :t);

julia> panel_id(p), panel_time(p)
([:s], :t)
```
"""
panel_id(p::PanelTable)::Vector{Symbol} = copy(getfield(p, :id))
panel_id(gp::GroupedTable{PanelTable}) = panel_id(getfield(gp, :parent))
panel_id(x) = _notpanel(:panel_id, x)

"""
    panel_time(p)

The name of the time column of the panel `p`. A grouped panel gives the name for the panel
it holds. Anything else is an error. See [`panel_id`](@ref) for an example.
"""
panel_time(p::PanelTable)::Symbol = getfield(p, :time)
panel_time(gp::GroupedTable{PanelTable}) = panel_time(getfield(gp, :parent))
panel_time(x) = _notpanel(:panel_time, x)

"""
    nseries(p)

The number of series of the panel `p`: the number of distinct id values, or 1 for a panel
with no id columns and at least one row, 0 for a panel with no rows. A grouped panel gives
the number for the panel it holds. Anything else is an error.

# Examples
```jldoctest
julia> using TableOps

julia> nseries(PanelTable((s = ["a", "b", "a"], t = [1, 1, 2]); id = :s, time = :t))
2
```
"""
nseries(p::PanelTable)::Int = getfield(getfield(p, :series), :ngroups)
nseries(gp::GroupedTable{PanelTable}) = nseries(getfield(gp, :parent))
nseries(x) = _notpanel(:nseries, x)

"""
    series_ids(p)

A `Table` with the id columns of the panel `p` and one row for each series, in the order of
the panel. A panel with no id columns gives a table with no columns (and so no rows, though
the panel has one series). A grouped panel gives the table for the panel it holds. Anything
else is an error.

# Examples
```jldoctest
julia> using TableOps

julia> series_ids(PanelTable((s = ["b", "a", "b"], t = [1, 1, 2]); id = :s, time = :t))
2×1 Table
 s
 String
 ──────
 a
 b
```
"""
function series_ids(p::PanelTable)::Table
    ids, gi, t = getfield(p, :id), getfield(p, :series), getfield(p, :table)
    firsts = gi.starts[1:gi.ngroups]
    _newtable(copy(ids),
        AbstractVector[_gather(_column(t, k, :series_ids), firsts) for k in ids])
end
series_ids(gp::GroupedTable{PanelTable}) = series_ids(getfield(gp, :parent))
series_ids(x) = _notpanel(:series_ids, x)

nrow(p::PanelTable)::Int = nrow(getfield(p, :table))
ncol(p::PanelTable)::Int = ncol(getfield(p, :table))
Base.names(p::PanelTable) = names(getfield(p, :table))
_column(p::PanelTable, name::Symbol, verb::Symbol)::AbstractVector =
    _column(getfield(p, :table), name, verb)
_pickall(verb::Symbol, picks::Tuple, p::PanelTable)::Vector{Symbol} =
    _pickall(verb, picks, getfield(p, :table))

Base.getproperty(p::PanelTable, name::Symbol) = _column(p, name, :getproperty)
Base.setproperty!(p::PanelTable, name::Symbol, v) = _argerror(:setproperty!,
    "a PanelTable cannot be changed in place", name,
    "Use mutate to get a new panel with the changed column.")
Base.propertynames(p::PanelTable, private::Bool = false) =
    propertynames(getfield(p, :table))

as_table(p::PanelTable) = getfield(p, :table)

function Base.copy(p::PanelTable)
    ix = getfield(p, :series)
    PanelTable(copy(getfield(p, :table)), copy(getfield(p, :id)), getfield(p, :time),
        GroupIndex(copy(ix.codes), copy(ix.perm), copy(ix.starts), ix.ngroups))
end

# The series index is derived, so only the table counts.
_samepanel(a::PanelTable, b::PanelTable) =
    getfield(a, :id) == getfield(b, :id) && getfield(a, :time) == getfield(b, :time)

Base.isequal(a::PanelTable, b::PanelTable) =
    _samepanel(a, b) && isequal(getfield(a, :table), getfield(b, :table))

Base.:(==)(a::PanelTable, b::PanelTable) =
    _samepanel(a, b) ? getfield(a, :table) == getfield(b, :table) : false

Base.hash(p::PanelTable, h::UInt) = hash(getfield(p, :table), hash(getfield(p, :id),
    hash(getfield(p, :time), hash(:PanelTable, h))))

Tables.istable(::Type{PanelTable}) = true
Tables.columnaccess(::Type{PanelTable}) = true
Tables.columns(p::PanelTable) = getfield(p, :table)
Tables.getcolumn(p::PanelTable, i::Int) = Tables.getcolumn(getfield(p, :table), i)
Tables.getcolumn(p::PanelTable, name::Symbol) =
    Tables.getcolumn(getfield(p, :table), name)
Tables.columnnames(p::PanelTable) = Tables.columnnames(getfield(p, :table))
Tables.schema(p::PanelTable) = Tables.schema(getfield(p, :table))

function _header(p::PanelTable)::String
    ids = getfield(p, :id)
    by = isempty(ids) ? "" : " by " * join((_name(n) for n in ids), ", ")
    "PanelTable: $(nseries(p)) series$by, time $(_name(getfield(p, :time)))"
end

Base.show(io::IO, p::PanelTable) = print(io, _header(p))

function Base.show(io::IO, m::MIME"text/plain", p::PanelTable)
    height, width = displaysize(io)
    println(io, get(io, :limit, false)::Bool ? _cutto(_header(p), width) : _header(p))
    show(IOContext(io, :displaysize => (height - 1, width)), m, getfield(p, :table))
end

function glimpse(io::IO, p::PanelTable)
    println(io, _cutto(_header(p), displaysize(io)[2]))
    glimpse(io, getfield(p, :table))
end

# Rows do not change, so the series index is shared.
_repanel(p::PanelTable, t::Table, id::Vector{Symbol} = getfield(p, :id),
         tm::Symbol = getfield(p, :time)) = PanelTable(t, id, tm, getfield(p, :series))

_pull(p::PanelTable, col)::AbstractVector = _pull(getfield(p, :table), col)

# An unpicked id or time column follows its first rename.
function _panelkey(k::Symbol, picked::Vector{Symbol}, renames, what::String)::Symbol
    k in picked && return k
    for (new, old) in pairs(renames)
        Symbol(old) == k && return new
    end
    _argerror(:select, "$what column of the panel would be removed", k,
        "Keep it among the picks, or call as_table first.")
end

function _select(p::PanelTable, picks::Tuple, renames)::PanelTable
    t = getfield(p, :table)
    out = _select(t, picks, renames)
    picked = _pickall(:select, picks, t)
    ids = Symbol[_panelkey(k, picked, renames, "an id") for k in getfield(p, :id)]
    _repanel(p, out, ids, _panelkey(getfield(p, :time), picked, renames, "the time"))
end

function _rename(p::PanelTable, renames)::PanelTable
    t = _rename(getfield(p, :table), renames)
    moved = Dict{Symbol,Symbol}(Symbol(old) => new for (new, old) in pairs(renames))
    tm = getfield(p, :time)
    _repanel(p, t, Symbol[get(moved, k, k) for k in getfield(p, :id)], get(moved, tm, tm))
end

_relocate(p::PanelTable, picks::Tuple, before, after)::PanelTable =
    _repanel(p, _relocate(getfield(p, :table), picks, before, after))

# Grouping a panel keeps it; groups may mix series.
function _group_by(p::PanelTable, picks::Tuple, sort::Bool,
                   verb::Symbol = :group_by)::GroupedTable{PanelTable}
    gt = _group_by(getfield(p, :table), picks, sort, verb)
    GroupedTable(p, getfield(gt, :keys), getfield(gt, :index))
end
# Sorted by id: a series starts where the id changes.
function _marknew!(new::BitVector, col::AbstractVector)
    for i in 2:length(col)
        new[i] |= !isequal(_nz(col[i - 1]), _nz(col[i]))
    end
end

function _series(t::Table, ids::Vector{Symbol})::GroupIndex
    n = nrow(t)
    new = falses(n)
    n > 0 && (new[1] = true)
    for k in ids
        _marknew!(new, _column(t, k, :PanelTable))
    end
    codes = cumsum(new)
    GroupIndex(codes, n == 0 ? 0 : codes[end])
end

# Rows ascending and distinct, so the panel order holds.
function _take(p::PanelTable, rows::AbstractVector{Int})::PanelTable
    t = _take(getfield(p, :table), rows)
    PanelTable(t, getfield(p, :id), getfield(p, :time), _series(t, getfield(p, :id)))
end

_gsorted(p::PanelTable, gi::GroupIndex, names::Vector{Symbol},
         verb::Symbol = :mutate)::Table = _gsorted(getfield(p, :table), gi, names, verb)
_needed(s::ColSpec, p::PanelTable)::Vector{Symbol} = _needed(s, getfield(p, :table))
_unpack(s::ColSpec, p::PanelTable, verb::Symbol, skip::Vector{Symbol}) =
    _unpack(s, getfield(p, :table), verb, skip)
_setcolumn(p::PanelTable, name::Symbol, v::Vector)::PanelTable =
    _repanel(p, _setcolumn(getfield(p, :table), name, v))

# An ungrouped panel runs its specs per series.
_byseries(p::PanelTable)::GroupedTable{PanelTable} =
    GroupedTable(p, getfield(p, :id), getfield(p, :series))

_skipcols(gp::GroupedTable{PanelTable}) = unique(vcat(getfield(gp, :keys),
    getfield(getfield(gp, :parent), :id), getfield(getfield(gp, :parent), :time)))

function _nopanelchange(name::Symbol, p::PanelTable)
    (name in getfield(p, :id) || name == getfield(p, :time)) && _argerror(:mutate,
        "an id or time column of a panel cannot be changed", name,
        "Changing it could move rows between series or out of time order; " *
        "call as_table first.")
end

function _protect(name::Symbol, gp::GroupedTable{PanelTable})
    _nopanelchange(name, getfield(gp, :parent))
    _nokeychange(name, getfield(gp, :keys))
end

# No rows: no series, so the plain path runs each spec once.
function _mutate(p::PanelTable, specs::Vector{ColSpec},
                 skip::Vector{Symbol})::PanelTable
    t = getfield(p, :table)
    all = unique(vcat(skip, getfield(p, :id), getfield(p, :time)))
    for s0 in specs, s in _unpack(s0, t, :mutate, all)
        _nopanelchange(s.name, p)
    end
    _repanel(p, _mutate(t, specs, all))
end

_mutate(p::PanelTable, specs::Vector{ColSpec})::PanelTable =
    getfield(_mutate(_byseries(p), specs), :parent)

_where(p::PanelTable, specs::Vector{ColSpec})::PanelTable =
    getfield(_where(_byseries(p), specs), :parent)

window_function(c::_GroupCond) = window_function(c.f)

_iswindow(s::ColSpec) = s.f isa Across ?
    any(f -> window_function(f[2]), _fnpairs(s.f.fns)) :
    window_function(s.f) || any(window_function, s.calls)

# The first group that holds two series, and those series.
function _mixed(gi::GroupIndex, sc::Vector{Int})::Tuple{Int,Int,Int}
    for g in 1:gi.ngroups
        a, b = gi.starts[g], gi.starts[g + 1] - 1
        s = sc[gi.perm[a]]
        for j in a + 1:b
            r = sc[gi.perm[j]]
            r == s || return (g, s, r)
        end
    end
    (0, 0, 0)
end

_serieslabel(p::PanelTable, s::Int)::String =
    _rowlabel(getfield(p, :table), getfield(p, :id), getfield(getfield(p, :series),
        :starts)[s])

function _checkwindows(gp::GroupedTable{PanelTable}, specs::Vector{ColSpec}, verb::Symbol)
    any(_iswindow, specs) || return
    p, keys = getfield(gp, :parent), getfield(gp, :keys)
    all(in(keys), getfield(p, :id)) && return
    g, s1, s2 = _mixed(getfield(gp, :index), getfield(getfield(p, :series), :codes))
    g == 0 && return
    # summarize groups by time itself, so group_by need not name it
    by = join((repr(k) for k in unique(vcat(keys, getfield(p, :id)))
               if !(verb === :summarize && k == getfield(p, :time))), ", ")
    _argerror(verb, "a window function runs over a group that mixes series",
        Text("group $(_grplabel((gp, g))) holds the series $(_serieslabel(p, s1)) and " *
             "$(_serieslabel(p, s2))"),
        "A lag, lead or rolling window must not cross series. Group by the id columns " *
        "as well, group_by(p, $by), " * (verb === :summarize ? "" : "or summarize to " *
        "the new level first, ") * "or call as_table first.")
end
_noarrange() = _argerror(:arrange, "a panel is always sorted by id, then time",
    Text("arrange on a PanelTable"),
    "Sort a plain table instead: as_table(p) |> arrange(...).")
_arrange(p::PanelTable, keys, by_group::Bool) = _noarrange()
_arrange(gp::GroupedTable{PanelTable}, keys, by_group::Bool) = _noarrange()

function _needpanelcols(p::PanelTable, names::Vector{Symbol})
    for k in getfield(p, :id)
        k in names || _argerror(:distinct, "an id column of the panel would be removed",
            k, "Pick it too, write keep_all = true, or call as_table first.")
    end
    getfield(p, :time) in names || _argerror(:distinct,
        "the time column of the panel would be removed", getfield(p, :time),
        "Pick it too, write keep_all = true, or call as_table first.")
end

# t holds rows of p in panel order, with its id and time.
_aspanel(p::PanelTable, t::Table)::PanelTable =
    PanelTable(t, getfield(p, :id), getfield(p, :time), _series(t, getfield(p, :id)))

function _distinct(p::PanelTable, picks::Tuple, keep_all::Bool)::PanelTable
    t = getfield(p, :table)
    names, kcols = _distinctcols(t, picks)
    keep_all || _needpanelcols(p, names)
    rows = _firstrows(kcols)
    keep_all ? _take(p, rows) : _aspanel(p, _take(_newtable(copy(names), kcols), rows))
end

function _distinct(gp::GroupedTable{PanelTable}, picks::Tuple,
                   keep_all::Bool)::GroupedTable
    p = getfield(gp, :parent)
    names, kcols = _distinctcols(getfield(p, :table), picks, getfield(gp, :keys))
    keep_all || _needpanelcols(p, names)
    rows = _firstrows(kcols)
    _regroup(gp, keep_all ? _take(p, rows) :
        _aspanel(p, _take(_newtable(copy(names), kcols), rows)), rows)
end

function _norepeat(verb::Symbol, p::PanelTable, rows::Vector{Int})
    for j in 2:length(rows)
        rows[j] == rows[j - 1] || continue
        names = vcat(getfield(p, :id), getfield(p, :time))
        _argerror(verb, "the result would hold an (id, time) pair twice",
            Text("$(_rowlabel(getfield(p, :table), names, rows[j])) in row $(rows[j])"),
            "A panel has one row for each pair: pick each row once, or call as_table " *
            "first.")
    end
end

# Panel order is kept, so a ranked choice is sorted.
function _panelrows(verb::Symbol, p::PanelTable, rows::AbstractVector{Int})::PanelTable
    r = sort!(Vector{Int}(rows))
    _norepeat(verb, p, r)
    _take(p, r)
end

function _slicegroups(gp::GroupedTable{PanelTable}, rows::Vector{Int}, verb::Symbol)
    p = getfield(gp, :parent)
    r = sort(rows)
    _norepeat(verb, p, r)
    _regroup(gp, _take(p, r), r)
end

function _slice(p::PanelTable, rows::AbstractVector)::PanelTable
    _checkrows(rows, nrow(p))
    _panelrows(:slice, p, _asint(rows))
end

_slice_head(p::PanelTable, n::Int)::PanelTable = _take(p, 1:min(n, nrow(p)))

function _slice_tail(p::PanelTable, n::Int)::PanelTable
    N = nrow(p)
    _take(p, N - min(n, N) + 1:N)
end

_slice_minmax(verb::Symbol, p::PanelTable, col::Symbol, n::Int, ties::Bool,
              desc::Bool)::PanelTable = _panelrows(verb, p,
    _minmax_rows(verb, getfield(p, :table), col, n, ties, desc))

_slice_sample(p::PanelTable, n::Int, rng, replace::Bool, shown = n)::PanelTable =
    _panelrows(:slice_sample, p, _samplerows(getfield(p, :table), n, rng, replace, shown))
_tally(p::PanelTable, picks::Tuple, name::Symbol)::Table =
    _tally(getfield(p, :table), picks, name)

# A panel summarize always sorts, so sort = false does not help.
_idorder(k::Symbol, col::AbstractVector) = _hasorder(col) || _argerror(:summarize,
    "a group key has no order", Text("$k with element type $(eltype(col))"),
    "A summarize of a panel sorts its groups by key, so give the column one element " *
    "type first, or call as_table first.")

function _idmissing(k::Symbol, col::AbstractVector)
    i = findfirst(ismissing, col)
    i === nothing || _argerror(:summarize, "a group column holds missing, a panel id " *
        "cannot", Text("$k is missing in group number $i"),
        "Drop those rows first, for example where(p, :$k => each(!ismissing)), or " *
        "call as_table first.")
end

# Per group and time point; the groups become the id.
function _summarizepanel(p::PanelTable, keys::Vector{Symbol},
                         specs::Vector{ColSpec})::PanelTable
    isempty(specs) && _nosummaries()
    tm = getfield(p, :time)
    ids = filter(!=(tm), keys)
    foreach(k -> _idorder(k, _column(p, k, :summarize)), ids)
    gt = _group_by(getfield(p, :table), (vcat(ids, tm),), true, :summarize)
    _checkwindows(GroupedTable(p, getfield(gt, :keys), getfield(gt, :index)), specs,
        :summarize)
    t = _summarize(gt, specs, tm)
    foreach(k -> _idmissing(k, _column(t, k, :summarize)), ids)
    PanelTable(t, ids, tm, _series(t, ids))
end

_summarize(p::PanelTable, specs::Vector{ColSpec})::PanelTable =
    _summarizepanel(p, Symbol[], specs)
_summarize(gp::GroupedTable{PanelTable}, specs::Vector{ColSpec})::PanelTable =
    _summarizepanel(getfield(gp, :parent), getfield(gp, :keys), specs)
# The grid is t0 + k * step, never repeated addition.
_gridpoint(t0, step, k::Int) = t0 + k * step
_wide(x::BigInt) = x
_wide(x::Integer) = Int128(x)
_gridpoint(t0::Integer, step::Integer, k::Int) = _wide(t0) + Int128(k) * _wide(step)

# Dates print as 2020-01-31 and 1 day, not as calls.
_timestr(x) = x isa AbstractString ? repr(x) : string(x)

function _stepkw(verb::Symbol, step)
    step === nothing && _argerror(verb, "step is required", Text("no step"),
        "Write $verb(p; step = 1), or step = Day(1) for dates.")
    step === missing && _argerror(verb, "step cannot be missing", step,
        "Write $verb(p; step = 1), or step = Day(1) for dates.")
    step
end

function _badstep(verb::Symbol, step, T::Type)
    _argerror(verb, "step cannot be added to the time column",
        Text("$(_timestr(step)) of type $(typeof(step)) for times of type $T"),
        "Use a step of the time's own kind: a number for numbers, Day(1) or " *
        "Month(1) for dates.")
end

# Whether the step is positive and finite; nothing if it has no order.
function _positive(step)::Union{Bool,Nothing}
    step isa AbstractFloat && !isfinite(step) && return false
    try
        isless(zero(step), step)
    catch e
        e isa MethodError || rethrow()
        nothing
    end
end

_notforward(verb::Symbol, step) = _argerror(verb, "step must move time forward",
    Text(_timestr(step)), "Use a positive step such as 1 or Day(1).")

# A step with no order must advance the first time of every series.
function _checkforward(verb::Symbol, t0, step)
    g = _gridpoint(t0, step, 1)
    try
        isless(t0, g) || _notforward(verb, step)
    catch e
        e isa MethodError || rethrow()
        _badstep(verb, step, typeof(t0))
    end
end

# Float grid points a step apart must not round together.
function _checkspacing(verb::Symbol, p::PanelTable, g::Int, t0, tl, step)
    t0 isa Number && step isa Number || return
    t0 isa AbstractFloat || step isa AbstractFloat || return
    F = typeof(t0 + step)
    F <: AbstractFloat || return
    e = eps(F(max(abs(t0), abs(tl))))
    (!isfinite(e) || F(step) >= 2 * e) || _precision(verb, p, g, tl, step)
end

function _precision(verb::Symbol, p::PanelTable, g::Int, ti, step)
    tm = getfield(p, :time)
    ids = getfield(p, :id)
    at = isempty(ids) ? "" : " in the series $(_serieslabel(p, g))"
    _argerror(verb, "step is below the precision of the times, or the times wrap " *
        "around", Text("$(_kwname(tm)) = $(_timestr(ti))$at, step = $(_timestr(step))"),
        "Use a larger step, or integer times (tenths as integers, not 0.1). A time of " *
        "day wraps at midnight and its step must be under a day: use DateTime for a " *
        "longer step or a series that crosses days.")
end

function _checkstep(verb::Symbol, tcol::AbstractVector, step)::Bool
    isempty(tcol) && return false
    t0 = tcol[1]
    g = try
        _gridpoint(t0, step, 1)
    catch e
        e isa Union{MethodError,InexactError,OverflowError} || rethrow()
        _badstep(verb, step, typeof(t0))
    end
    try
        isless(t0, g)
    catch e
        e isa MethodError || rethrow()
        _badstep(verb, step, typeof(t0))
    end
    pos = _positive(step)
    pos === false && _notforward(verb, step)
    pos === nothing
end

_sametime(a, b) = isequal(_nz(a), _nz(b))

function _kadd(verb::Symbol, step, k::Int, d::Int)::Int
    s, over = Base.Checked.add_with_overflow(k, d)
    over && _argerror(verb, "step is far smaller than the time span",
        Text(_timestr(step)), "Use a larger step.")
    s
end

# Grid index of ti after index k (tp is the grid point k): 0 if ti is
# off the grid, -1 if the grid stalls where it brackets ti. A grid
# that falls (a wrap) puts ti between its last point and the wrap.
function _gridfind(verb::Symbol, t0, step, ti, tp, k::Int)::Int
    lo, vlo = k + 1, _gridpoint(t0, step, k + 1)
    isless(vlo, tp) && return 0
    isless(tp, vlo) || return -1
    _sametime(vlo, ti) && return lo
    isless(ti, vlo) && return 0
    d = 1
    v = _gridpoint(t0, step, _kadd(verb, step, lo, d))
    while isless(vlo, v) && isless(v, ti)
        lo, vlo = lo + d, v
        d *= 2
        v = _gridpoint(t0, step, _kadd(verb, step, lo, d))
    end
    hi, vhi = lo + d, v
    while hi - lo > 1
        mid = lo + (hi - lo) ÷ 2
        vm = _gridpoint(t0, step, mid)
        if isless(vlo, vm) && isless(vm, ti)
            lo, vlo = mid, vm
        else
            hi, vhi = mid, vm
        end
    end
    isless(vhi, vlo) && return 0
    isless(vlo, vhi) || return -1
    _sametime(vhi, ti) ? hi : 0
end

function _offgrid(verb::Symbol, p::PanelTable, g::Int, t0, step, ti)
    tm = getfield(p, :time)
    ids = getfield(p, :id)
    at = isempty(ids) ? "" : " in the series $(_serieslabel(p, g))"
    hint = t0 isa AbstractFloat || step isa AbstractFloat ?
        " A float step such as 0.1 has rounding error: use integer times, for example " *
        "tenths as integers." : t0 isa Number ? "" :
        " A month-end series is on the grid of Month(1) only if it starts on a 31st: " *
        "start it there, or store the first day of each month."
    _argerror(verb, "a time is not on the grid of its series",
        Text("$(_kwname(tm)) = $(_timestr(ti))$at, the grid is " *
             "$(_timestr(t0)) + k * $(_timestr(step))"),
        "Every time of a series must be its first time plus a whole number of steps: " *
        "check step, or move the times onto the grid first." * hint)
end

# ks[i] is the grid index of row i; returns the gaps.
function _gridseries!(verb::Symbol, ks::Vector{Int}, times::AbstractVector, a::Int,
                      b::Int, step, p::PanelTable, g::Int)::Int
    t0 = times[a]
    ks[a] = 0
    gaps = 0
    b > a && _checkspacing(verb, p, g, t0, times[b], step)
    for i in a + 1:b
        k = _gridfind(verb, t0, step, times[i], times[i - 1], ks[i - 1])
        k == 0 && _offgrid(verb, p, g, t0, step, times[i])
        k < 0 && _precision(verb, p, g, times[i], step)
        ks[i] = k
        gaps += k - ks[i - 1] - 1
    end
    gaps
end

# Grid index of every row, and the missing grid points.
function _grid(verb::Symbol, p::PanelTable, step)::Tuple{Vector{Int},Int128}
    tcol = _column(getfield(p, :table), getfield(p, :time), verb)
    gi = getfield(p, :series)
    ks = zeros(Int, nrow(p))
    isempty(tcol) && return ks, Int128(0)
    probe = _checkstep(verb, tcol, step)
    count = Int128(0)
    for g in 1:gi.ngroups
        a, b = gi.starts[g], gi.starts[g + 1] - 1
        probe && b > a && _checkforward(verb, tcol[a], step)
        count += _gridseries!(verb, ks, tcol, a, b, step, p, g)
    end
    ks, count
end

"""
    has_gaps(p; step)
    has_gaps(; step)

`true` if a series of the panel `p` skips a point of its regular grid, `false` otherwise.
`step` is required: a number for numbers (`1`), a `Dates` period for dates (`Day(1)`,
`Month(1)`). The grid of a series starts at its first time `t0` and holds `t0 + k * step`
for `k = 0, 1, …`, up to its last time; each series has its own grid. The grid is computed
as `t0 + k * step`, not by adding `step` again and again, so a series of month ends that
starts on a 31-day month has no gaps with `Month(1)`. Every time of a series must lie on its
grid: a time between two grid points is an `ArgumentError`, because there is no step that
describes the series. A float step has rounding error (`0.1`); use whole steps for floats.
`step` must move time forward, and must be of the time's own kind (`Day(1)` is no step
for numbers). Grid points that do not strictly increase, because the step is below the
precision of float times (a float step must be at least twice the spacing of the floats at
the series' times, so `1.25` is too small at `1e16`) or because a time of day wraps at
midnight, are an `ArgumentError`. For a time of day (`Time`) the step must be less than one
day: use `DateTime` for longer steps and for series that cross days. A grouped panel is
checked as the panel it holds. The second form returns a function of a panel, for use with
`|>`.

# Examples
```jldoctest
julia> using TableOps

julia> p = PanelTable((s = ["a", "a", "a"], t = [1, 4, 7]); id = :s, time = :t);

julia> has_gaps(p; step = 1), has_gaps(p; step = 3)
(true, false)
```
"""
has_gaps(x; step = nothing) = _hasgaps(_table(x, :has_gaps), _stepkw(:has_gaps, step))
has_gaps(; step = nothing) = (s = _stepkw(:has_gaps, step); x -> has_gaps(x; step = s))

_hasgaps(p::PanelTable, step)::Bool = _grid(:has_gaps, p, step)[2] > 0
_hasgaps(gp::GroupedTable{PanelTable}, step)::Bool = _hasgaps(getfield(gp, :parent), step)
_hasgaps(x, step) = _notpanel(:has_gaps, x)

function _checkfill(fill)::NamedTuple
    fill isa NamedTuple || _argerror(:fill_gaps, "fill must be a NamedTuple", fill,
        "Write fill = (x = 0, label = \"none\"), or leave it out for missing.")
    for (k, v) in pairs(fill)
        v === nothing && _argerror(:fill_gaps, "a fill value cannot be nothing",
            Text("$k = nothing"), "Use missing to leave the rows empty, or leave $k " *
            "out of fill.")
        (v isa AbstractVector || _notvalue(v) || _istable(v)) && _argerror(:fill_gaps,
            "a fill value must be one value", Text("$k = $(_fmt_value(v))"),
            "Give one value, for example $k = 0.")
    end
    fill
end

# A fill joins the column type by the combine rule.
function _filltype(name::Symbol, col::AbstractVector, v)::Type
    T = eltype(col)
    v === missing && return Union{Missing,T}
    S, V = nonmissingtype(T), typeof(v)
    S === Union{} && return Union{Missing,V}
    C = S === V ? S : _combine(Type[S, V])
    C === nothing && _argerror(:fill_gaps, "a fill value does not fit its column",
        Text("$name holds $T, the value $(_fmt_value(v)) has type $V"),
        "Give a value of the column's type; numbers combine, other types do not.")
    if C <: AbstractFloat
        i = _maybeint(T) ? findfirst(x -> !_isexact(x, C), col) : nothing
        i === nothing || _argerror(:fill_gaps, "an integer has no exact $C value",
            Text("$name holds $(col[i])"), "Give an integer fill value, for example " *
            "$name = 0, or convert the column yourself. $C holds every integer up to " *
            "2^$(precision(C)).")
        _isexact(v, C) || _argerror(:fill_gaps, "an integer fill value has no exact " *
            "$C value", Text("$name holds $T, the fill value $v is not exact in $C"),
            "Give a $C fill value, or an integer up to 2^$(precision(C)).")
    end
    Missing <: T ? Union{Missing,C} : C
end

function _fillcol(col::AbstractVector, ::Type{R}, pos::Vector{Int}, nout::Int,
                  v)::Vector{R} where {R}
    out = Vector{R}(undef, nout)
    fill!(out, v)
    for i in eachindex(pos)
        out[pos[i]] = col[i]
    end
    out
end

function _gridtime(::Type{S}, t0, step, k::Int)::S where {S}
    g = _gridpoint(t0, step, k)
    g isa S && return g
    c = try
        convert(S, g)
    catch e
        e isa Union{MethodError,InexactError,OverflowError} || rethrow()
        nothing
    end
    c !== nothing && _sametime(c, g) && return c
    _argerror(:fill_gaps, "a grid time is not a value of the time column",
        Text("$(_timestr(g)), not of type $S"),
        "Use a step that keeps the times in the type of the column.")
end

# src[j]: row that output row j copies the id from.
function _fillpos!(pos::Vector{Int}, src::Vector{Int}, newpos::Vector{Int},
                   newt::Vector{S}, ks::Vector{Int}, gi::GroupIndex,
                   times::AbstractVector, step, p::PanelTable) where {S}
    j = m = 0
    for g in 1:gi.ngroups
        a, b = gi.starts[g], gi.starts[g + 1] - 1
        t0 = times[a]
        for i in a:b
            if i > a
                prev::S = times[i - 1]
                for k in ks[i - 1] + 1:ks[i] - 1
                    j += 1
                    m += 1
                    src[j] = i - 1
                    newpos[m] = j
                    newt[m] = _gridtime(S, t0, step, k)
                    isless(prev, newt[m]) || _precision(:fill_gaps, p, g, newt[m], step)
                    prev = newt[m]
                end
                ks[i] - ks[i - 1] > 1 && !isless(prev, times[i]) &&
                    _precision(:fill_gaps, p, g, times[i], step)
            end
            j += 1
            pos[i] = j
            src[j] = i
        end
    end
end

function _putnew!(out::AbstractVector, newpos::Vector{Int}, newt::AbstractVector)
    for m in eachindex(newpos)
        out[newpos[m]] = newt[m]
    end
    out
end

function _fillgaps(p::PanelTable, step, fill::NamedTuple)::PanelTable
    t, ids, tm = getfield(p, :table), getfield(p, :id), getfield(p, :time)
    names, cols = getfield(t, :names), getfield(t, :columns)
    for k in keys(fill)
        k in names || _notfound(:fill_gaps, k, names)
        (k in ids || k == tm) && _argerror(:fill_gaps,
            "a fill value for an id or time column", k,
            "New rows take the id of their series and a time of the grid; " *
            "leave $k out of fill.")
    end
    types = Type[(n in ids || n == tm) ? eltype(c) :
        _filltype(n, c, get(fill, n, missing)) for (n, c) in zip(names, cols)]
    ks, count = _grid(:fill_gaps, p, step)
    count == 0 && return p
    count * length(names) > Sys.total_memory() ÷ sizeof(Int) &&
        _argerror(:fill_gaps,
        "too many rows would be added", Text("$(_rows(count)) to add to $(_rows(nrow(p)))"),
        "Check step: the grid is much finer than the data.")
    gi, tcol = getfield(p, :series), _column(t, tm, :fill_gaps)
    count = Int(count)
    nout = nrow(p) + count
    pos, src, newpos = Vector{Int}(undef, nrow(p)), Vector{Int}(undef, nout),
        Vector{Int}(undef, count)
    newt = Vector{nonmissingtype(eltype(tcol))}(undef, count)
    _fillpos!(pos, src, newpos, newt, ks, gi, tcol, step, p)
    out = AbstractVector[]
    for (j, n) in enumerate(names)
        push!(out, n in ids ? _gather(cols[j], src) :
            n == tm ? _putnew!(_gather(cols[j], src), newpos, newt) :
            _fillcol(cols[j], types[j], pos, nout, get(fill, n, missing)))
    end
    PanelTable(_newtable(copy(names), out), ids, tm, GroupIndex(gi.codes[src], gi.ngroups))
end

_fillgaps(gp::GroupedTable{PanelTable}, step, fill) = _argerror(:fill_gaps,
    "new rows would belong to no group", Text("a grouped panel"),
    "Call ungroup first, and group_by again afterwards.")
_fillgaps(x, step, fill) = _notpanel(:fill_gaps, x)

"""
    fill_gaps(p; step, fill = (;))
    fill_gaps(; step, fill = (;))

The panel `p` with a row for every point of the regular grid that a series skips. `step` is
required and the grid is the one of [`has_gaps`](@ref): each series runs from its own first
time to its own last, at `t0 + k * step`. A new row has the id of its series and the time of
the grid point; every other column is `missing`, or the value that `fill` gives for it, a
`NamedTuple` such as `(x = 0,)`. A fill value joins the column's element type by the combine
rule of the design (an `Int` fill in a `Float64` column stays `Float64`; a `Float64` fill in
an `Int` column makes the column `Float64`; text with numbers is an error), and a column
without a fill value gets `Union{Missing,T}`. A fill for an id or time column, or for a
column that does not exist, is an error. If nothing is missing the panel is returned as it
is, with its types unchanged. A time that is not on the grid is an error (see
[`has_gaps`](@ref)), and so is a step that keeps a grid time out of the time column's type
(`1.5` for `Int` times, or a `Float64` grid point that a `Float32` column cannot hold
exactly). A step below the precision of the times is an error too, and for a time of day
the step must be less than one day: use `DateTime` for longer steps and for series that
cross days. A grouped panel is refused: its new rows would have no group. The second form
returns a function of a panel, for use with `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> p = PanelTable((s = ["a", "a", "a"], t = [1, 2, 4], x = [1.0, 2.0, 4.0]);
                      id = :s, time = :t);

julia> r = fill_gaps(p; step = 1, fill = (x = 0.0,));

julia> r.t, r.x
([1, 2, 3, 4], [1.0, 2.0, 0.0, 4.0])
```
"""
fill_gaps(x; step = nothing, fill = (;)) =
    _fillgaps(_table(x, :fill_gaps), _stepkw(:fill_gaps, step), _checkfill(fill))
function fill_gaps(; step = nothing, fill = (;))
    s, f = _stepkw(:fill_gaps, step), _checkfill(fill)
    x -> fill_gaps(x; step = s, fill = f)
end
"""
    @fill_gaps(p; step, fill = (;))
    p |> @fill_gaps(; step, fill = (;))

[`fill_gaps`](@ref). The keyword values (`step`, `fill`) are ordinary Julia expressions,
never column names, so the macro only adds the pipe form and the table-first rule of the
other macros.

# Examples
```jldoctest
julia> using TableOps

julia> p = PanelTable((s = ["a", "a"], t = [1, 3]); id = :s, time = :t);

julia> @fill_gaps(p; step = 1).t
3-element Vector{Int64}:
 1
 2
 3
```
"""
macro fill_gaps(args...) _expand(:fill_gaps, args) end

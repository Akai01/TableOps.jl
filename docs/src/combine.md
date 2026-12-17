# Combining tables

Put tables together: below each other ([`bind_rows`](@ref)), beside each other
([`bind_cols`](@ref)), or as sets of rows (`union`, `intersect`, `setdiff`). Every argument
is any Tables.jl table, except that the first table of `union`, `intersect` and `setdiff`
must be a TableOps table. The [Design](design.md) has the rules.

| Function | Result |
|---|---|
| [`bind_rows`](@ref) | the rows of every table, columns matched by name (`UNION ALL`) |
| [`bind_cols`](@ref) | the columns of every table, rows paired by position |
| `union` | the distinct rows of both tables (`UNION`) |
| `intersect` | the distinct rows of `x` that are in `y` (`INTERSECT`) |
| `setdiff` | the distinct rows of `x` that are not in `y` (`EXCEPT`) |

```@docs
bind_rows
bind_cols
Base.union(::TableOps.AbstractTable, ::Any)
Base.intersect(::TableOps.AbstractTable, ::Any)
Base.setdiff(::TableOps.AbstractTable, ::Any)
```

## Columns of different types

The columns of one name combine as in [`mutate`](@ref): numbers by the combine rule (`Int`
with `Float64` is `Float64`, and an integer that has no exact `Float64` is an error), text
types (`String`, `SubString`, the strings of CSV.jl) as `String`. Any other mix is an error
that names the column, both types and the two tables:

```jldoctest
julia> using TableOps

julia> try
           bind_rows(Table(; v = [1]), Table(; v = ["a"]))
       catch err
           println(replace(err.msg, ". " => ".\n"))
       end
bind_rows: a column has types that do not combine.
Got v holds Int64 in table 1 and String in table 2.
Numbers combine with numbers and text with text; any other mix is an error.
Convert the column in one table first, for example with mutate.
```

## Absent columns

`bind_rows` writes `missing` where a table has no such column, and the column then holds
`Union{Missing,T}` whatever the rows are (the type follows from the tables, not the data,
as for the columns of a join):

```jldoctest
julia> using TableOps

julia> r = bind_rows(Table(; a = [1, 2]), Table(; b = ["x"]));

julia> r.a
3-element Vector{Union{Missing, Int64}}:
 1
 2
  missing

julia> r.b
3-element Vector{Union{Missing, String}}:
 missing
 missing
 "x"
```

## Set operations

Rows are equal as `isequal` says: `missing` equals `missing`, `NaN` equals `NaN`, and
`-0.0` equals `0.0`. The result lists each distinct row once, in the order of its first
appearance. The tables need the same column names, in any order:

```jldoctest
julia> using TableOps

julia> x = Table(; a = [1, 1, missing], b = ["p", "p", "q"]);

julia> y = Table(; b = ["q", "r"], a = [missing, 2]);

julia> union(x, y).a
3-element Vector{Union{Missing, Int64}}:
 1
  missing
 2

julia> intersect(x, y).b
1-element Vector{String}:
 "q"
```

## Panels and groups

`bind_rows` of [`PanelTable`](@ref)s with the same id and time gives a panel, with the rows
in panel order; an (id, time) pair that two tables share is an error. A panel with a plain
table is an error: call [`as_table`](@ref) first. `bind_cols` keeps the groups of its
first table, but a panel among its inputs, grouped or not, is an error: a panel keeps its
rows sorted by id and time, so the rows of another table may not line up. Match the rows
with [`left_join`](@ref) on the id and time columns, or call [`as_table`](@ref) first when
the rows are known to line up. The set operations give a plain `Table`. A
[`GroupedTable`](@ref) is an error in `bind_rows` and in the set operations (call
[`ungroup`](@ref) first), because a new row has no group.

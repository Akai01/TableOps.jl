# TableOps.jl

Fast, tidyverse- and SQL-style table verbs for any
[Tables.jl](https://github.com/JuliaData/Tables.jl) table, in pure Julia with Tables.jl as the only dependency.

!!! warning "In development"
    TableOps is being built; the planned API is in the [Design](design.md) page.

```@docs
TableOps
Table
as_table
nrow
ncol
glimpse
```

## Column pickers

```@docs
AbstractSelector
resolve
everything
of_type
except
```

## Column specifications

```@docs
each
```

## Column verbs

```@docs
select
TableOps.rename
relocate
pull
mutate
```

## Row verbs

```@docs
TableOps.where
arrange
desc
distinct
slice
slice_head
slice_tail
slice_min
slice_max
slice_sample
```

## Grouping

```@docs
GroupedTable
group_by
ungroup
summarize
n_distinct
tally
grouped_reduce
```

## Macros

The macro form of the verbs, with bare column names; see the [Design](design.md) for the
rules. A bare name is the column if the table has one, otherwise the variable; `$name`
forces the variable, `:name` the column.

```@docs
@select
@rename
@relocate
@pull
@mutate
@where
@arrange
@distinct
@slice
@slice_head
@slice_tail
@slice_min
@slice_max
@slice_sample
@group_by
@ungroup
@summarize
@summarise
@tally
```

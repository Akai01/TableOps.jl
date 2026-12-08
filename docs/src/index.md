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

## Reference

- [Column pickers](pickers.md)
- [Column specifications](specs.md)
- [Column verbs](columns.md)
- [Row verbs](rows.md)
- [Grouping](grouping.md)
- [Joins](joins.md)
- [Combining tables](combine.md)
- [Panels](panels.md)
- [Helpers](helpers.md)
- [Rolling windows](windows.md)
- [Macros](macros.md)
- [Design](design.md)

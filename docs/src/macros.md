# Macros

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
@fill_gaps
@inner_join
@left_join
@right_join
@full_join
@semi_join
@anti_join
@cross_join
@bind_rows
@bind_cols
```

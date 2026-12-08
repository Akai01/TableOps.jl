# Benchmarks

A separate environment, so the benchmark tools and the packages compared against
never become dependencies of TableOps.

```bash
julia --project=bench -e 'using Pkg; Pkg.develop(path="."); Pkg.instantiate()'
julia --project=bench bench/run.jl
```

`bench/run.jl` (added in the performance phase) builds synthetic tables from
10³ to 10⁷ rows and measures load time, first-call time, run time and
allocations for TableOps and DataFrames.jl. Results go to `bench/results.md`.

`bench/window.jl` measures the rolling windows (sum, mean, minimum, maximum,
variance, standard deviation and `rolling`) from 10⁴ to 10⁶ rows.

`bench/joins.jl` measures `left_join`, `inner_join` and `semi_join` against DataFrames.jl
from 10⁴ to 10⁶ left rows (a right table a tenth the size), on dense integer, sparse
integer and text keys, and `left_join` on two integer key columns.

`bench/combine.jl` measures `bind_rows` (also with other columns and with `id`),
`bind_cols`, `union`, `intersect` and `setdiff` against DataFrames.jl (`vcat`, `hcat`,
`unique` of a `vcat`, `semijoin` and `antijoin` on all columns), for two tables of 10⁴ to
10⁶ rows with an integer, a float and a text column.

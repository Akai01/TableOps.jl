# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Combining tables: `bind_rows(x, y, ...; id = nothing, name = table)` stacks tables (SQL
  `UNION ALL`) with columns matched by name, the first table's order and then each new
  name; a column that a table lacks is `missing` there and `Union{Missing,T}` in the
  result, whatever the rows. `id = :source` adds a first column of `String`s naming each
  row's table, by position or by the name given as `name = table`. `bind_cols(x, y, ...)`
  puts columns side by side and needs equal row counts and no repeated name. Both have a
  pipe form (`x |> bind_rows(y)`) and the macros `@bind_rows` and `@bind_cols`. `union`,
  `intersect` and `setdiff` (and `∪`, `∩`) of Julia now work on whole rows of TableOps
  tables: distinct rows, in order of first appearance, with `missing` as one value, `NaN`
  equal to `NaN` and `-0.0` equal to `0.0`; the columns are matched by name, in any order.
  Columns that two tables share combine as in `mutate`, and the result types do not depend
  on the rows. `bind_rows` of panels with the same id and time is a panel and refuses a
  repeated (id, time) pair; `bind_cols` keeps the groups of its first table and refuses a
  panel (its rows are sorted by id and time, so another table may not line up: use
  `left_join` or `as_table` first); the set operations return a plain table; grouped
  inputs of `bind_rows` and the set operations are an error (call `ungroup` first).
  `bench/combine.jl` compares them with DataFrames.jl.
- The combine rule now joins text types: `String`, `SubString`, the strings of CSV.jl and
  any other `AbstractString` combine to `String`, not only in the keys of a join. A
  `mutate`, `summarize` or `case_when` result that mixes them, a `lag` or `lead` default
  of another text type, and a `fill_gaps` fill value of another text type are no longer an
  error; `Char` and `Symbol` are still not text. The fix text of these errors now says
  that text combines with text.
- Joins: `inner_join`, `left_join`, `right_join`, `full_join`, `semi_join`, `anti_join`
  and `cross_join`, with the macros `@inner_join` and so on, and a pipe form
  (`x |> left_join(y; by = :id)`). `by` is required (`:id`, `[:a, :b]` or `[:a => :b]`);
  `missing` keys match nothing unless `match_missing = true`; `NaN` matches `NaN` and
  `-0.0` matches `0.0`. Rows come in left order, the matches of a row in right order, then
  the unmatched right rows. A key that is duplicated on both sides is an error unless
  `relationship = :many_to_many`; `:one_to_one`, `:one_to_many` and `:many_to_one` check
  the whole key column of the side called one. Key columns combine as in `mutate` (an
  integer without an exact `Float64` is an error; two text types join as `String`); the
  non-key columns of the side that may lack a match are `Union{Missing,T}` whatever the
  data; clashing names get `suffix = ("_x", "_y")`. A panel `x` stays a panel in
  `inner_join`, `left_join`, `semi_join` and `anti_join` (an (id, time) pair repeated by
  the join is an error), and a grouped `x` keeps its groups in the same four. `cross_join`
  and a many-to-many join that would not fit in memory are an error before anything is
  allocated. Hash joins on integer codes, built on the smaller table; `bench/joins.jl`
  compares them with DataFrames.jl.
- Rolling windows for `mutate`, `where` and `summarize`: `rolling_sum`, `rolling_mean`,
  `rolling_min`, `rolling_max`, `rolling_var`, `rolling_std` and `rolling(f, x, k)`, with
  `partial = true` for the first `k - 1` rows. A window holds the `k` rows that end at the
  current row; a `missing` or `NaN` in a window propagates. Minima and maxima are O(n), sums
  and means O(n) on realistic data (O(n·k) at worst, for windows that cancel while mixing
  very different scales); float sums are compensated and keep `Inf` and `NaN` from leaking
  into later windows; integer sums are exact or an error; variances are accurate on data
  with a large offset or a large value that has left the window. They run once per group and
  per series, are window helpers (`window_function` is `true`), and a panel refuses them
  over groups that mix series; the message now reads "A lag, lead or rolling window must not
  cross series."
- `PanelTable(x; id, time)`, a table of time series sorted by id and time, with
  `panel_id`, `panel_time`, `nseries` and `series_ids`. Construction checks that each
  (id, time) pair is unique and that time (and every id) has no `missing`. An ungrouped
  panel runs `mutate` and `where` per series, so `lag` and `cumsum` never cross series;
  `group_by` keeps the panel, and a window helper over a group that mixes series is an
  error in `mutate`, `where` and `summarize`, also through an interpolated `$f`, a
  pipe (`x |> lag`) or a helper passed as a value (`map(lag, x)`, `lag ∘ f`);
  `summarize` gives a new panel per group and time point; `arrange`,
  and a `select`, `distinct` or `mutate` that would drop or change the id or time
  columns, are errors that name the fix; `slice*` return the rows in panel order and
  refuse a repeated row.
- `has_gaps(p; step)`, `fill_gaps(p; step, fill)` and `@fill_gaps` for panels: the regular
  grid of a series is `t0 + k * step` (`Day(1)` and `Month(1)` work, a month-end series
  starting on a 31st has no false gaps), a time off the grid is an error, `fill` values
  join the column types by the combine rule, and every other column becomes `missing` in
  the new rows. A step below the precision of the times, or a time of day that wraps at
  midnight, is an error; the step of a time of day must be less than a day (use
  `DateTime` for longer steps).
- Vector helpers for `mutate`, `where` and `summarize`: `lag` and `lead` (`k`, `default`;
  a negative `k` is an error, the result type follows the combine rule), `row_number`,
  `min_rank`, `dense_rank`, `percent_rank`, `cume_dist` and `ntile` (`missing` stays
  `missing`, `NaN` is the largest value, `percent_rank` of one value is `0.0`), `between`
  (three-valued, as SQL) and `case_when(cond => value, …; default = missing)`. On a grouped
  table they run once per group, so a `lag` starts again in each group.
- `window_function(f)`: `true` for the helpers whose value depends on the order of the rows
  (`lag`, `lead`), which a panel refuses over groups that mix series; the ranks give
  `false`; add a method for your own helper.
- `across(cols, fns; names = "{col}_{fn}")` in `mutate`, `summarize`, `@mutate` and
  `@summarize`: one result for each picked column and function, `fns` a function, a vector
  or a `NamedTuple`; pickers leave out the group columns; it runs before the named
  specifications; `names` with `{col}` and `{fn}`; two results with one name, a function
  meant for one value (`ismissing`, `string`; write `each(ismissing)`) and a function ending
  in `!` are errors.
- Macros with bare column names: `@select`, `@rename`, `@relocate`, `@pull`
  (`@select(dt, store, revenue)` or `dt |> @select(store, revenue)`).
- Macros `@mutate` and `@where` with bare column names (`@where(dt, revenue > 100)`).
  Operators work element by element, functions get whole columns, and a Base test of
  one value given a whole column (`ismissing(x)`) is an error that names the dotted fix.
  On a grouped table `@where` with a single value per group (`sum(revenue) > 10`) keeps or
  drops whole groups, as SQL `HAVING`; the function form `where` needs `t -> sum(t.x) > 10`
  for that. `@where(t, true)` and `@where(t, false)` keep every row or none.
- Macros `@arrange`, `@distinct`, `@slice`, `@slice_head`, `@slice_tail`, `@slice_min`,
  `@slice_max`, `@slice_sample`, `@group_by`, `@ungroup`, `@summarize`, `@summarise` and
  `@tally` with bare column names; keyword values (`n`, `rng`, `name`, ...) are ordinary
  Julia values.
- In a macro, a first argument that is a table when the code runs is the table, also a
  call that returns one (`@select(load(), store)`); `pull()`, `slice()`, `slice_min()` and
  `slice_max()` without their argument are an `ArgumentError`.
- Macro rules: a bare name is the column if the table has one, otherwise the variable;
  `$name` forces the variable and `:name` the column. `sum(revenue)` of one column is
  `:revenue => sum`, so the fast reductions apply, and `n()` is the number of rows of the
  group. `c ? a : b` is `ifelse.(c, a, b)` and evaluates both branches; an `if` without
  `else` is an error. A name that is neither a column nor a variable is an error that
  names both; a bare name in a picker position that holds a function is an error too
  (write `$pred`).
- Column pickers print as written: `everything()`, `of_type(Int64)`,
  `except(:a, "b")`.
- `group_by`, `ungroup` and `GroupedTable`: the group index is computed once;
  groups are sorted by key (`sort = false` keeps first appearance), `missing` is
  one group, sorted last; printing shows the number of groups and the keys, cut to the
  display width, and the table below it is one line shorter. `group_by` needs at
  least one column, replaces an earlier grouping, and needs `sort = false` for keys
  with no order (`Complex`, `Any`). `ungroup` and `as_table` give the parent table.
- `==`, `isequal`, `hash` and `copy` for a grouped table: equal keys, equal groups in
  the same order and equal parents (`==` can return `missing`, as for `Table`); `copy`
  is independent of the source. `gt.col = v` is an error with the fix.
- `mutate` on a grouped table: each specification runs per group (`:x => cumsum`,
  `name = t -> …`); a result of length 1 is repeated for the group; results of
  different groups must have the same element type, except that fixed-size numbers
  combine: integers to the wider integer type (a signed and an unsigned type to the
  smallest signed type that holds both; `UInt128` with a signed type is an error, unless
  a float is also present),
  floats to the wider float, and integers with floats to a float of at least
  `Float64`; an integer that `Float64` cannot hold exactly (some beyond 2^53) is an
  error, and so is any other mix (`Bool`, `BigInt`, `Rational`, `Complex`, `String`).
  A result that mixes numbers inside one group, or in `mutate` on a plain table,
  combines the same way; a group column cannot be changed. A vector value
  (`name = [1, 2]`) is used per group: its length must be the group's or 1.
- `where` and `distinct` on a grouped table work per group: a condition sees the
  whole group, a function of the table may give one value for the group
  (`where(gt, t -> sum(t.x) > 3)` keeps whole groups), groups left with no rows
  disappear, and `distinct` adds the group columns to its picks, keys first.
- `slice`, `slice_head`, `slice_tail`, `slice_min`, `slice_max`, `slice_sample` and
  `arrange` on a grouped table: the slice verbs run per group and return the rows
  group by group; `arrange(…; by_group = true)` orders by group first. On a grouped
  table with no rows, `mutate`, the `slice_*` verbs and `arrange` act as on an
  ungrouped table with no rows, and `where` returns no rows without running its
  conditions.
- `summarize` (alias `summarise`): one value per group, group columns first; a table
  that is not grouped is one group, also with no rows; each result must be one value,
  and a vector, even of length 1, is an error; `grouped_reduce` is the
  extension point for fast reductions.
- `n_distinct` counts distinct values or rows (`missing` is one value, as in
  `distinct`; a column that does not use 1-based indexing is counted by position).
  `summarize` computes `length`, `n_distinct`, `first` and `last`
  (concrete columns), `minimum` and `maximum` of `Bool`, `Int8`–`UInt64`, `Float32` and
  `Float64`, and the `sum` of `Bool` and `Int8`–`Int64`/`UInt8`–`UInt64`, in one pass
  per column; each gives the same value (`isequal`) and type as calling the function
  on each group. Results of different groups combine as in `mutate`. A
  floating-point `sum` is the result of calling `sum` on each group's values. A
  function of one column is called once per group on a view of that group's values, so
  `mean`, `var`, `std`, `median` and `quantile` from Statistics work in `summarize`,
  with exact results, without TableOps depending on Statistics.
- `tally`: the number of rows per key (`missing` is one key), sorted by key; `tally(t)`
  counts all rows, `tally(gt)` counts per group, and `tally(gt, picks...)` counts per
  group and pick.
- `select`, `rename`, `relocate` and `pull` accept a grouped table; `select`
  refuses to drop a group column and, like `rename`, follows a renamed one.
- `slice_sample`: a reproducible random sample of rows; `rng` is required,
  `replace = true` samples with replacement, and without replacement an `n`
  larger than the table is an error.
- `slice_min` and `slice_max`: the `n` smallest or largest rows with
  `with_ties`; `missing` is never selected, and in a column with `missing`
  asking for more rows than there are known values is an error.
- `slice`, `slice_head` and `slice_tail`: rows by number (out of range is an
  error that shows the valid range), the first or the last `n` rows.
- `distinct`: the first row of each distinct key, in order; `missing` is one
  value, `NaN` equals `NaN` and `-0.0` equals `0.0`, also inside a `Complex`
  key.
- `arrange` and `desc`: a stable sort by several keys; `missing` last in
  both directions, `NaN` after `Inf`, `-0.0` and `0.0` tie.
- `where`: keeps the rows where every condition is `true` (`false` and
  `missing` are dropped); a condition that is not `Bool` or `missing` is an
  error. A condition on columns must give one value per row (write
  `:x => each(==(1))`, not `:x => ==(1)`); only a function of the table may
  give one value for the whole table. An empty column name in a
  specification is an error.
- `mutate` for ungrouped tables: columns from `name = :col`, `:col => f`,
  `[:a, :b] => f`, `name = value` and `name = t -> …`. A tuple, `NamedTuple`,
  matrix, set, dictionary, table, generator, `skipmissing`, `keys`, `values` or
  other `Base.Iterators` iterator, given as a value or returned by a function,
  is an error, not a constant, and so is `nothing` (use `missing`). A column
  that mixes element types is an error, except that fixed-size numbers combine as
  under grouped `mutate`.
- `select` (with renaming), `rename`, `relocate` and `pull`, each in table-first
  and pipe form.
- `each` for elementwise column specifications.
- Column pickers: `everything`, `of_type`, `except`, name predicates,
  `AbstractSelector` and `resolve`.
- `Table`: a table type that keeps the column vectors of any Tables.jl table
  (row tables are converted to columns), or builds one from keyword columns.
  Rows with different column names are an error, not a silent drop.
- Column access with `t.col`, `names`, `copy`, `isequal`, `==` and the Tables.jl
  interface for `Table`.
- `as_table`, `nrow` and `ncol`.
- Table printing (size, column names and types, first and last rows) and
  `glimpse` (one line per column).
- Package skeleton: module, test suite with Aqua.jl, documentation with the
  design, CI on Julia 1.10 and the latest release.

### Fixed

- A column specification with a function ending in `!` (`:a => sort!`) is an error in
  every verb, as it changed the input table.
- `@where(t |> group_by(:g), sum(a) > 1)` and `@where(t |> @group_by(g), ...)` give a
  table, as `@where(group_by(t, :g), ...)` (a pipe whose last stage is a table function
  or a macro call is the table).
- A function that ends in `!` and is written `$f` in a macro expression (`$(sort!)(a)`,
  `a |> $f!`) is an error, as `sort!(a)` is; it sorted the input column.

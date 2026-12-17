# Design

This page is the design of TableOps.jl: what it does, how each verb behaves and
why. It is the reference for contributors. Where a rule rests on published work,
the [References](#References) section lists the source; rules with no such
support are marked *(own choice)*.

## Goals

TableOps brings tidyverse- and SQL-style data manipulation to Julia: easy to read, fast,
and correct. Six principles decide every design question, in this order when
they conflict:

1. **Scientifically, statistically and methodologically correct.** No result is
   silently wrong. Missing values are never dropped or invented without the user
   asking.
2. **A good user experience.** One clear name per operation, safe defaults,
   errors that say what went wrong and how to fix it.
3. **Fast.** Quick to load, quick on the first call, quick on large tables.
4. **Light.** Pure Julia; Tables.jl is the only dependency.
5. **Compatible.** Any Tables.jl table goes in; every result is a Tables.jl
   table, so CSV.jl, Arrow.jl, DataFrames.jl and the rest work with it.
6. **Julia 1.10 and later.**

The names follow the tidyverse and SQL. The implementation is original: no code
is read from, translated from or modelled on another package.

## A first example

```julia
using TableOps

dt = (store = ["A", "A", "B"], date = [1, 2, 1], revenue = [10.0, 20.0, 5.0])

# Macro form: bare column names.
@select(dt, store, date, revenue) |> @group_by(store) |>
    @summarize(store_revenue = sum(revenue))

# Function form: the same result.
select(dt, :store, :date, :revenue) |> group_by(:store) |>
    summarize(store_revenue = :revenue => sum)
```

## Scope

Version 0.1 contains everything below.

| Area | Functions |
|---|---|
| Table | `Table`, `as_table`, `glimpse`, `nrow`, `ncol`, `names`, `copy`, printing |
| Columns | `select`, `rename`, `relocate`, `mutate`, `pull` |
| Column pickers | any name predicate (`startswith("x")`, `endswith`, `contains` with a string or a `Regex`, a function), `everything()`, `of_type(T)`, `except(cols...)` |
| Rows | `where`, `arrange`, `desc`, `distinct`, `slice`, `slice_head`, `slice_tail`, `slice_min`, `slice_max`, `slice_sample` |
| Groups | `GroupedTable`, `group_by`, `ungroup`, `summarize` (alias `summarise`), `tally`, `across` |
| Helpers | `n_distinct`, `lag`, `lead`, `row_number`, `min_rank`, `dense_rank`, `percent_rank`, `cume_dist`, `ntile`, `between`, `case_when`, `each` (and `n()` inside macros) |
| Windows | `rolling_sum`, `rolling_mean`, `rolling_min`, `rolling_max`, `rolling_var`, `rolling_std`, `rolling` |
| Joins | `inner_join`, `left_join`, `right_join`, `full_join`, `semi_join`, `anti_join`, `cross_join` |
| Combine | `bind_rows`, `bind_cols`, `union`, `intersect`, `setdiff` |
| Reshape | `pivot_longer`, `pivot_wider`, `separate`, `unite` |
| Missing values | `drop_missing`, `replace_missing`, `fill_missing`, `complete` |
| Nesting | `nest`, `unnest` |
| Panels | `PanelTable`, `panel_id`, `panel_time`, `nseries`, `series_ids`, `has_gaps`, `fill_gaps` |
| Macros | one per verb: `@select`, `@where`, `@mutate`, `@summarize`, … |
| Extension | `AbstractSelector`, `resolve`, `window_function`, `grouped_reduce` |

Out of scope: reading and writing files (CSV.jl, Arrow.jl and others already
produce Tables.jl tables), plotting, and SQL strings.

Julia already has `ifelse`, `coalesce`, `cumsum`, `accumulate`, `skipmissing`,
`startswith`, `endswith` and `contains`; TableOps uses them and does not add its
own versions.

The extension functions are exported because Julia 1.10 has no `public`
keyword.

### Statistics

`mean`, `median`, `var`, `std` and `quantile` live in the Statistics standard
library. TableOps does not depend on it, not even weakly: `summarize(:x => mean)`
calls `Statistics.mean` on each group's values, so the result is exactly what
Statistics gives, and the general path is fast enough (10^6 rows, 10^5 groups:
about 12 ms) *(own choice)*.

### SQL to TableOps

| SQL | TableOps |
|---|---|
| `SELECT a, b` | `select` |
| `WHERE` | `where` |
| `GROUP BY` | `group_by` |
| `SUM()`, `AVG()`, `COUNT(*)` | `summarize`, `tally` |
| `HAVING` | `where` after `summarize`, `where(gt, t -> …)` on a grouped table, or `@where(gt, sum(x) > 3)` |
| `ORDER BY` | `arrange` |
| `SELECT DISTINCT` | `distinct` |
| `LIMIT` | `slice_head` |
| `INNER/LEFT/RIGHT/FULL JOIN` | `inner_join`, `left_join`, `right_join`, `full_join` |
| `CROSS JOIN` | `cross_join` |
| `WHERE x IN (SELECT …)` | `semi_join` |
| `WHERE NOT EXISTS (SELECT …)` | `anti_join` |
| `UNION ALL` / `UNION` | `bind_rows` / `union` |
| `INTERSECT` / `EXCEPT` | `intersect` / `setdiff` |
| `CASE WHEN` | `case_when` |
| `COALESCE` | `coalesce.` |
| window `LAG`, `LEAD`, `ROW_NUMBER`, `RANK` | `lag`, `lead`, `row_number`, `min_rank` |
| window `DENSE_RANK`, `PERCENT_RANK`, `CUME_DIST`, `NTILE` | `dense_rank`, `percent_rank`, `cume_dist`, `ntile` |
| `x BETWEEN a AND b` | `between` |

## Core types

### `Table`

An immutable table that stores its columns without type parameters:

- `names::Vector{Symbol}`
- `columns::Vector{AbstractVector}`
- a `Dict{Symbol,Int}` from name to position

All columns have the same length and all names are unique; the constructor
checks both. The storage is deliberately untyped so that a verb that changes the
set of columns does not trigger new compilation (see [Performance](#Performance)).

- `Table(x)` accepts any Tables.jl table (column or row access) and keeps the
  source's column vectors as they are, without copying.
- `Table(; a = [1, 2], b = ["x", "y"])` builds a table from keyword columns.
- `t.revenue` returns a column, whatever the column is called (internal code
  uses `getfield`, so a column named `names` or `columns` is fine).
  `names(t)` returns a `Vector{Symbol}` *(own choice, as Tables.jl)*;
  `nrow(t)` and `ncol(t)` give the size.
- `copy(t)` copies every column, so changing a column of the copy leaves `t`
  unchanged. The copy is shallow: mutable values inside cells (a vector in a
  cell, say) are shared.
- `Table` implements the Tables.jl column interface (`Tables.istable`,
  `Tables.columnaccess`, `Tables.columns`, `Tables.getcolumn`,
  `Tables.columnnames`, `Tables.schema`).
- Printing shows the size, each column's name and element type, and the first
  and last rows, cut to the display size. `glimpse(t)` shows one line per
  column.

Columns a verb creates are plain `Vector`s with a specific element type, never
`Vector{Any}`; a column that holds `missing` is `Vector{Union{Missing,T}}`.

### `GroupedTable`

A `Table` (or a `PanelTable`) plus its group columns and a group index computed
once by `group_by`:

- the group number of every row,
- the rows ordered by group,
- the first row of each group in that order,
- the number of groups.

`summarize`, `mutate`, `where`, the `slice_*` verbs and the window helpers reuse
this index; none recomputes it. `ungroup` returns the parent table.

Verbs keep the groups and their order. A verb that would break the grouping is an
error naming the fix (`ungroup` first): `select` without a group column, and
`mutate` of a group column. `rename` of a group column, also `select(new = :g)`,
renames the key. `distinct` adds the group columns to its picks, keys first, as
dplyr does. On a grouped table with no rows, `mutate`, the `slice_*` verbs
and `arrange` behave as on an ungrouped table with no rows *(own choice)*; `where`
does not run its conditions (there is no group) and returns no rows, but still reports a
name that is not a column (see `where` below).

`group_by` needs at least one column and replaces any earlier grouping; a key
whose element type has no order (`Complex`, `Any`) needs `sort = false`. Groups
that lose all their rows (`where`, `slice_*`) disappear. Two grouped tables are
equal when their keys, their group order and their data are; a grouped table is
never equal to a plain table, and it cannot be changed in place *(own choice)*.

### `PanelTable`

A table of several time series: a `Table` plus its `id` columns (zero or more;
zero means a single series) and one `time` column. See [Panels](#Panels).

## The three forms of every verb

1. **Table first:** `select(dt, :store, :date)`. `dt` may be any Tables.jl
   table; anything other than a TableOps type is wrapped with `Table(dt)`.
2. **Pipe:** `select(:store, :date)` returns a function of a table, so
   `dt |> select(:store) |> group_by(:store)` works.
3. **Macro:** `@select(dt, store, date)` or `dt |> @select(store, date)`.

The table-first and pipe forms are told apart by dispatch on the first argument:
a TableOps type, or any `x` with `Tables.istable(x)`, is the table. A join or
`bind_rows` or `bind_cols` with a single table argument is the pipe form:
`x |> left_join(y; by = :id)`.

Exception: the set operations `union`, `intersect` and `setdiff` extend Julia's
own functions for TableOps tables and have no pipe form, because `union(x)`
already has a meaning in Julia.

The macros only rewrite their arguments into the function form; they add no
verb logic of their own (one exception: on a grouped table a `@where`
condition may give one value per group, see Missing values).

### Column specifications in the function form

A function always receives **whole columns**:

| Spec | Meaning |
|---|---|
| `:revenue` | the column |
| `:revenue => sum` | `sum(revenue)` |
| `[:revenue, :cost] => (r, c) -> r .- c` | a function of several columns |
| `name = spec` | the result is called `name` (in `mutate`, `summarize`) |
| `name = :other` | a copy of column `other` under a new name |
| `name = vector` | a new column, if its length is the row count (`mutate`); in a grouped table every value, a vector included, is used per group, so its length must be 1 or the group's row count |
| `name = value` | any other value is a constant, repeated for every row (`mutate`) |
| `name = t -> …` | a function of the (group's) sub-table |

`each(f)` applies `f` element by element, for short elementwise specs:
`where(t, :revenue => each(>(100)))`, `mutate(t, r = :revenue => each(round))`
*(own choice)*.

A function whose name ends in `!` (`sort!`) is an error in a specification, as it would
change the input table's column: write `sort` or a function that returns a new vector
(`each(f!)` is not checked).

`across(cols, fns; names = "{col}_{fn}")` stands among the specifications of `mutate` and
`summarize`, without a name, and makes one spec `name = col => f` for each column that
`cols` picks and each function in `fns` (a function, `each(f)`, a vector of functions, or a
`NamedTuple`; a function gets a whole column, as everywhere). In `names`, `{col}` is the
column and `{fn}` the function's name or its key in the `NamedTuple`; a lambda or a
function that holds values (`Base.Fix2(+, 1)`, `f ∘ g`, `Returns(1)`) has no name, so
`{fn}` needs a `NamedTuple`. It is expanded when the verb runs: in `mutate`, every
`across` runs before the named specs (the function form cannot know the order of writing)
and every function of one `across` reads the columns as they were before that `across`
(none reads another's result); a later `across` and the named specs see its results. In
`summarize` it sees the table's columns. A picker (not a name) leaves out the group
columns. Two results with one name are an error (in `mutate` a name that an earlier spec
made is replaced, as for any spec); a picker that picks nothing adds nothing, and a
`summarize` left with no result is an error. Each function gets a whole column, so a
function meant for one value (`ismissing`, `string`, the whole-column list of the macros)
or that changes its argument (a name ending in `!`) is an error: write `each(ismissing)`
or `sort`. `across(cols)` without functions, `across` in `where` and `across` with a
name are errors *(own choice; dplyr's `across` is sequential, replaces a column by default
and has `if_all`/`if_any`)*.

Column names may be `Symbol`s or `String`s in pickers and on the left of a
`=>`. On the right of `name =`, only a `Symbol` names a column: a `String` there
is a constant (`mutate(t, region = "EU")`). A vector whose length is neither 1
nor the row count is an error. A tuple, `NamedTuple`, matrix, set,
dictionary, table, generator, `skipmissing`, `keys`, `values` or other
`Base.Iterators` iterator (`zip`, `enumerate`, …), given as a value or
returned by a function, is an error rather than a constant, so a forgotten
`collect` is never repeated silently: write `name = [x]` to put one in every
row. `nothing`, given as a value or returned by a function, or a column holding
only `nothing`, is an error too (often a forgotten `return`); an absent value
is `missing`.

### Column pickers

Wherever columns are chosen (`select`, `across`, `relocate`, `pivot_longer`,
`drop_missing`, …):

- a name or a vector of names;
- a predicate on the column name, such as Julia's `startswith("rev")`,
  `endswith("_x")`, `contains("sales")`, `contains(r"^q[1-4]$")`, or any
  function `String -> Bool`;
- `everything()`; `of_type(T)` (columns whose element type, ignoring `missing`,
  is a subtype of `T`); `except(cols...)` (all columns but these). A column of
  element type `Missing` is picked only when `Missing <: T`; an empty column of
  element type `Union{}` is picked by every `of_type` *(own choice)*.

`select` keeps the order in which columns are picked; a column picked twice
appears once, at its first position. `select(t, new = :old)` renames while
selecting.

### Signatures

The table-first form of each verb; the pipe form drops `t`.

```julia
select(t, cols...; new = :old, …)        rename(t; new = :old, …)
relocate(t, cols...; before = nothing, after = nothing)   # default: to the front
pull(t, col)                             mutate(t, specs...; name = spec, …)
where(t, specs...)                       # several conditions are combined with AND
arrange(t, keys...; by_group = false)    desc(col)
distinct(t, cols...; keep_all = false)
slice(t, rows)                           slice_head(t; n)    slice_tail(t; n)
slice_min(t, col; n = 1, with_ties = true)   slice_max(t, col; n = 1, with_ties = true)
slice_sample(t; n, rng, replace = false)
group_by(t, cols...; sort = true)        ungroup(gt)
summarize(t, specs...; name = spec, …)   tally(t, cols...; name = :n)
across(cols, fns; names = "{col}_{fn}")  # fns: a function, a vector or a NamedTuple
lag(x, k = 1; default = missing)         lead(x, k = 1; default = missing)
row_number(x)   min_rank(x)   dense_rank(x)   percent_rank(x)   cume_dist(x)
ntile(x, k)     between(x, lo, hi)       n_distinct(xs...)
case_when(cond => value, …; default = missing)   each(f)
rolling_mean(x, k; partial = false)      rolling(f, x, k; partial = false)
inner_join(x, y; by, relationship = nothing, match_missing = false, suffix = ("_x", "_y"))
cross_join(x, y; suffix = ("_x", "_y"))
bind_rows(x, y, more...; id = nothing, name = t)   bind_cols(x, y, more...)
```

`slice_min` / `slice_max` with `with_ties = true` keep every row tied with the
`n`-th value. `bind_rows(…; id = :source)` adds a column naming the source table
(its position, or the keyword name when tables are given as `name = t`), as a `String`.

## Macros

| You write | It becomes |
|---|---|
| `revenue` | the column `revenue` if the table has one, otherwise the variable `revenue` |
| `$threshold` | always the variable `threshold` |
| `:revenue` | always the column `revenue` |
| arithmetic and comparison operators: `+ - * / ^ % ÷ == != ≠ < <= ≤ > >= ≥ ≈ ≉`, `!`, `&`, `\|`, `⊻`, unary `-` | elementwise: `.+`, `.==`, `.<`, `.!`, `.&`, … |
| `a && b`, `a \|\| b` | `a .& b`, `a .\| b` (three-valued with `missing`) |
| `a < b < c` | `(a .< b) .& (b .< c)` |
| `c ? a : b` | `ifelse.(c, a, b)` |
| `x in s`, `x ∈ s`, `x ∉ s` | `in.(x, Ref(s))`, `∉.(x, Ref(s))`: membership of each element in `s` |
| `//`, `\`, `<<`, `>>`, `~` | unchanged: not elementwise (`\` of two vectors is a least-squares solve) |
| `===`, `!==`, `≡`, `≢` | an error for a column (one value for the whole column); write `.===`, `.!==` (`ismissing.(x)` for `x === missing`, `.!isnothing.(x)` for `x !== nothing`) |
| `sum(revenue)`, `myfun(x)` | unchanged: the function gets whole columns |
| `log.(revenue)` | unchanged: elementwise because the user wrote the dot |
| `n()` | the number of rows in the current group (macros only; `n` is not exported, so users keep `n` as a variable name; the function form writes `t -> nrow(t)`) |
| `var"unit price"` | the column named `unit price` |
| `-store` (in a picker) | `except(:store)` |
| `desc(revenue)` | `desc(:revenue)` |

- Operators are elementwise; functions are not. A function that is not
  elementwise by construction gets the dot from the user: `log.(revenue)`. This
  is Julia's own rule, so a mistake is an error, never a silently wrong result.
- Whether a bare name is a column or a variable is decided when the code runs:
  the macro cannot know the table's columns when the code is written. A column
  wins over a variable of the same name; `$x` forces the variable.
- Names bound inside the expression are not rewritten: lambda arguments
  (`x -> x + 1`), comprehension and generator variables, `let` bindings, and
  keyword names in calls (`round.(x; digits = 2)`).
- Inside a lambda, a comprehension, a generator or a `do` block written in the
  expression, operators are not dotted: they keep Julia's meaning for one
  element (`map(v -> v == [1, 2], lists)` gives one `Bool` per row). The names
  used in it are still resolved as columns or variables *(own choice)*.
- The Base functions that test one value give one value when they get a whole
  column, so in an expression they are an error when an argument is a vector (a
  column, a computed column such as `x + 1`, or a vector variable;
  `ismissing(sum(x))` is fine): `ismissing`, `isnothing`, `iszero`, `isreal`,
  `isunordered`, `isascii`, the path tests (`ispath`, `isfile`, `isdir`,
  `islink`, `isfifo`, `issocket`, `isblockdev`, `ischardev`, `ismount`,
  `issetuid`, `issetgid`, `issticky`), the value and type tests (`isbits`,
  `isimmutable`, `ismutable`, `isabstracttype`, `isbitstype`, `isconcretetype`,
  `isdispatchtuple`, `ismutabletype`, `isprimitivetype`, `isstructtype`,
  `issingletontype`), and
  with two arguments `isequal`, `isless`, `isapprox` and `isa` (`x isa T`);
  `coalesce`, `something`, `string`, `repr`, `cmp`, `max`, `min`, `minmax` and
  `clamp` with a vector among the arguments; `get` and `haskey` with a vector as
  the key; so is every identity comparison, `x === y`, `x !== y`, `x ===
  missing`, `x !== nothing` (and `≡`, `≢`). Each would silently ignore every row
  (in a grouped `@where`, keep or drop a whole group). The error names the fix,
  the same call with a dot: `ismissing.(x)`, `isapprox.(x, y)`,
  `.!ismissing.(x)`. `x ≈ y` and `x ≉ y` are dotted like the other comparison
  operators. The check looks at the values when the code runs, outside nested
  lambdas and comprehensions; to compare two whole vectors on purpose, call a
  function of your own. Only direct calls and `x |> f` are checked: an indirect
  form (a curried `isequal(v)(x)` or `in(s)(x)`, a composition `(ismissing ∘
  identity)(x)`, a lambda `x |> (v -> ismissing(v))`, a variable holding the
  function) passes unseen and gives one value for the column. The list was found
  by calling the `is…` functions of Base on whole vectors *(own choice)*.
- An expression must not change its input in place: `x .= …`, `x .+= …`, `x[i] =
  …`, `x.f = …` and calls of functions whose name ends in `!` (`sort!(x)`,
  `push!(x, 1)`, `x |> sort!`) on a column or variable name are errors (the
  verbs never modify their input; a function written `$f` or `$(f)` in the head
  of a call or after `|>` is checked once, when the code runs, whatever its
  argument); write the new value (`x = x .+ 1`, `sort(x)`), copy first
  (`t = copy(x)`, then change `t`), or write `$x` to
  change a variable on purpose. Forced columns (`:x`) are always checked; inside
  `@.` an `=` is `.=` and is checked too. A name bound to `x` itself or to a
  view or alias of it (`t = x`, `t = view(x, 1:2)`, `t = ifelse(c, x, y)`) is
  checked as well; only the calls `copy deepcopy similar zeros ones fill collect
  falses trues Vector Array Dict Set sort map filter reverse unique vcat hcat
  cat` (also with curly forms such as `Vector{Int}(…)` and as `x |> copy`),
  dotted calls, the elementwise operators, array literals, `T[]` and
  comprehensions are taken as new arrays, so write `t = copy(x)`. A call, `'` or
  macro on the left of `.=` is an error unless it is one of those calls. Lambda
  parameters and `$x` are not checked. Only the direct forms are seen: a
  function that changes its argument (without `!` in its name, or through a
  helper such as `foreach(sort!, (x,))` or `sort! ∘ identity`), an element
  reached through a lambda parameter, a container that holds `x` (`t = [x]; t[1]
  .= 0`, `fill(x, n)`, `copy([x])`), `shuffle!($rng, x)` and `x[]` change the
  column unseen, as in the function form. Any other left side that is not a
  name, `$x` or a new array (`(x::Vector{Int}) .= 0`, `(true ? x : y) .= 0`) is
  an error *(own choice)*.
- Questions about a whole column are allowed and give one value for the column:
  `isempty`, `issorted`, `isperm`, `allunique`, `isdisjoint`, `issetequal`,
  `issubset` (and `⊆ ⊇ ⊈ ⊉ ⊊ ⊋`), `∋ ∌`, `all`, `any`, `allequal`,
  `isassigned`, `isdefined`. `isempty(x)` of a string column asks whether the
  column has no
  rows; write `isempty.(x)` to test each string.
- A spec that names no column (`k * 2`, `rand()`, `sum($v)`) is computed once
  for the whole table, not per group: `rand()` in a grouped `@mutate` is the
  same value in every group.
- An assignment (`s = …`, `s += …`) or a call of a `…!` function inside `c ? a :
  b`, `if`, `&&` or `||` is an error, also inside a lambda or comprehension
  written there, because both branches are computed for every row: write `a = …;
  b = …; c ? a : b`. (A `?:` inside a lambda keeps Julia's meaning.) `$(…)` is
  an escape.
- A Symbol that is a whole specification is the column of that name, as `name =
  :y` is in the function form: `y = :x`, and `y = k` or `y = $k` with `k = :x`,
  and `y = $(:x)`, all copy the column `x`. (In `@where`, write `:y`: a variable
  holding a Symbol is an error there, "a condition must give true, false or
  missing. Got … :y of type Symbol".) Inside a larger expression `$(:x)`
  is the Symbol itself, a value.
- A variable is seen where the macro call runs: a name that a function assigns
  only later, or on a branch not taken, is not defined there, so it is the error
  below.
- A name that is neither a column nor a variable is an `ArgumentError` naming
  both possibilities (and a close column name, when exactly one is close).
  `missing`, `nothing`, `end` and `begin` are never columns.
- `$e` is any Julia expression, evaluated once in the user's scope and used as a
  value: `$threshold` forces a variable, `$(:a)` is the Symbol `:a` inside an
  expression, `$(limit + 1)` a computed value. `:name` inside an expression is
  the column vector, never a Symbol.
- A string with interpolation, `"id_$x"`, is `string.("id_", x)`: one string per
  row.
- In a picker position (`select`, `group_by`, `arrange`, …) a bare name is a
  column when the table has one, otherwise the variable (`cols = [:a, :b]` then
  `@select(dt, cols)`); a variable that holds a function is an error (write
  `$pred` to use it as a predicate); `:a`, strings and functions written in
  place are used as they are; `-p` is `except(p)`; `[a, b]` is a vector of
  names; `a:c` is an error (name the columns); `desc` takes a name, not an
  expression; any other expression is Julia in the user's scope. Keyword values
  (`n`, `by_group`, `sort`, `keep_all`, `with_ties`, `rng`, `replace`, `name`)
  are always Julia values, never column names.
- `across(cols, fns, names = …)` is a specification of `@mutate` and `@summarize` without a
  name. `cols` is a picker, so a bare name is a column; `fns` and `names` are plain Julia
  values, never rewritten (`$x` is allowed), and a function gets whole columns. In
  `@mutate` a later specification sees the columns it makes. In both macros an `across`
  written after a named specification is an error, because it would run first (`@mutate`)
  or reorder the result columns (`@summarize`) *(own choice)*. In `@summarize` a bare name
  that an `across` makes, while a variable of that name exists, is an error: write `$a`
  for the variable, or compute the value again.
- In `@mutate`, a later specification sees the columns made by the earlier ones;
  `@summarize` specifications are independent, so a bare name that is the name of an
  earlier specification there is an error (write `:a` for the column or `$a` for the
  variable) *(own choice)*.
- `sum(revenue)` of one column is the function form `:revenue => sum` (the fast
  reductions apply); `n()` is the number of rows of the group, without reading a
  column. A lambda (`name = t -> …`, or a whole `@where` condition `t -> …`) or
  a `lhs => f` pair as a whole specification is the function form and is used as
  it is.
- The first argument is the table in these cases: a macro call
  (`@select(@where(t, x > 1), store)`), and a first argument that is not a bare
  name when there are more positional arguments than the pipe form of the verb
  takes (`@slice_min(load(), revenue)`; `@slice`, `@slice_min`, `@slice_max` and
  `@pull` take one, `@slice_head`, `@slice_tail`, `@slice_sample` and `@ungroup`
  none), both decided when the macro expands; a bare name of a variable that
  holds a table; and any other first argument that is not a column reference and
  returns a table (`@select(load(), store)` works like `@select(load(),
  :store)`, for every verb), both decided when the code runs. In `@mutate` and
  `@summarize` any unnamed first expression that is not a bare name is the
  table. In `@where` a first condition that contains no bare name and whose
  value is a table is the table, and so is a call of a TableOps function that
  returns a table, or a pipe whose last stage is one or a macro call
  (`@where(group_by(t, :g), sum(x) > 1)`, `@where(t |> group_by(:g), ...)`;
  `Table`, `as_table` and the verbs, not `pull`), decided when the macro
  expands; for any other call write
  `$(f(x))` or pipe. Otherwise every argument is a column or a value, and the
  macro returns the pipe form, a function of a table. In a stored pipe (`p =
  @where(flag(), revenue > 1)`) such a first condition without a bare name is
  evaluated
  once, when the pipe is built; the other conditions are evaluated for each
  table the pipe is applied to. If a variable holding a table has the same name
  as a column the user means, `:name` forces the column.
- Write the parentheses, `@where(t, x > 1)`. Without them the macro takes the
  rest of the line as its arguments (`t |> @where x > 1 |> f` passes `x > 1 |>
  f`), and `where (x)` with a space is a Julia parse error.

## Behaviour

### Missing values

- **Calculations propagate `missing`.** `sum([1, missing])` is `missing`. To
  skip missing values the user says so: `sum(skipmissing(revenue))`. Dropping
  them silently would be a hidden assumption about why they are missing.
- **`where` keeps only rows where the condition is `true`.** `false` and
  `missing` rows are dropped, as SQL `WHERE` does. A condition that is not `Bool`
  or `missing` is an error. Note for the docs: `!(x == 1)` also drops rows where
  `x` is `missing`. `where` evaluates every condition on the whole table and
  combines them with AND. A condition on columns must give one value per row;
  only a function of the table may give one value for the whole table
  *(own choice)*.
  On a grouped table the macro `@where` may give one value for a group (a single
  value, or a vector of length 1): `@where(g, sum(revenue) > 10)` keeps all the
  group's rows when it is `true` and drops them when it is `false` or `missing`,
  as SQL `HAVING` does. The function form does not: there `where(gt, :x => f)`
  must give one value per row, because Julia's `==`, `in` and `ismissing` on a
  whole column give one `Bool` (`:x => ==(1)`), which would silently keep or
  drop whole groups; write `where(gt, t -> sum(t.x) > 3)` for a condition on the
  group. The macro rewrites operators element by element and refuses the
  whole-column predicates (`ismissing(x)`, `isequal(x, v)`, `isapprox(x, y)`,
  …), so its one value is an aggregate the user wrote. On a grouped table with
  no rows the conditions are not evaluated (there is no group), so the result
  has no rows, as in SQL; a name that is not a column is still reported. In the
  macro a literal `true` or `false` is a condition on no column, like a variable
  that holds it: it keeps every row or none (the function form refuses it).
- **Grouping:** all `missing` keys form one group, listed last. In `distinct`
  and `tally`, `missing` is one key as well, so the verbs agree; `distinct` keeps
  the first occurrence, in the original order (see Order) *(own choice)*.
  `n_distinct` counts `missing` as one value too, as dplyr and polars do
  *(own choice; pandas' `nunique` skips it)*.
- **Joins:** `missing` keys never match (as SQL `NULL`); `match_missing = true`
  makes them match. `NaN` keys are ordinary values and match each other.
  `anti_join` keeps a row whose key is `missing`, as `NOT EXISTS` does; SQL's
  `NOT IN` returns no row at all when the subquery holds a `NULL`, which
  `anti_join` never does.
- **Key equality** (grouping, `distinct`, joins, set operations) is Julia's
  `isequal`, except that `-0.0` and `0.0` are the same key, as they are the same
  number *(own choice)*.
- **Pivots:** `pivot_wider` writes `missing` for absent combinations
  (`values_fill =` sets another value); `pivot_longer` keeps missing values
  (`drop_missing = true` removes them). Implicit missing values become
  explicit, never silently lost.

### Helpers

The helpers are functions of whole columns, so a grouped `mutate` runs them once per group
(a `lag` starts again in each group) and a panel runs them per series; they take the rows in
the order they have, and the user sorts first with `arrange` *(own choice)*.

- `lag(x, k = 1; default = missing)` and `lead`: `k` is a non-negative integer. A negative
  `k` is an error that names the other function, because a shift that silently looks ahead
  leaks the future into a forecast; `k = 0` copies `x`; `k` of at least the length gives
  only `default`. `default` is one value and joins the column's type by the combine rule
  (a `missing` default makes `Union{Missing,T}`); text with numbers is an error. The type
  comes from the types of the arguments, not from the values.
- Ranks (`row_number`, `min_rank`, `dense_rank`, `percent_rank`, `cume_dist`, `ntile`):
  `missing` stays `missing` and is not counted; `NaN` is an ordinary value, after `Inf`,
  as `arrange` orders it, and `-0.0` equals `0.0` *(own choice; dplyr and pandas make
  `NaN` missing, polars ranks it last)*. Equal values share the smallest place
  (`min_rank`), the next number (`dense_rank`), or are numbered in row order
  (`row_number`). `percent_rank` is `(min_rank - 1) / (m - 1)` with `m` the values that
  are not missing, and `0.0` for one value (SQL; dplyr gives `NaN`); `cume_dist` is the
  last place of the run over `m`. `ntile(x, k)` cuts the `m` values, sorted with
  ties in row order, into `k` groups (limited to `m`) whose sizes differ by at most
  one, the larger groups first (as SQL `NTILE`); equal values can fall in two groups.
  A value without an order (`Complex`, `Any`) is an error.
- `between(x, lo, hi)` is `(x >= lo) & (x <= hi)` with three-valued logic, as SQL and dplyr
  do: `between([10], missing, 8)` is `[false]`, and with `lo > hi` every value of `x` that
  is not `missing` gives `false`. Bounds are one value or one value per row.
- `case_when(cond => value, …; default = missing)`: the first `true` condition wins, a
  `missing` condition is not met (as SQL `CASE`), conditions are vectors of `Bool` or
  `missing` of one length, values and `default` are one value or one value per row. The
  values combine by the combine rule; the result can hold `missing` when `default` is
  `missing` or a value can *(own choice)*.

### Order

Every verb has a documented, deterministic output order.

- `arrange` is a stable sort. `missing` sorts last, also with `desc`
  *(own choice)*. `NaN` follows Julia's `isless` (after `+Inf`). `-0.0` and `0.0`
  are one key: they tie and keep the input order, as in key equality
  *(own choice)*.
- `arrange` on a grouped table sorts the whole table and ignores the groups
  unless `by_group = true` *(own choice)*.
- `slice_min` and `slice_max` return the rows in ranked order, ties in input
  order (a panel keeps its own order, see Panels). `missing` is never selected. In a
  column with `missing`, an `n` above the number of present values is an error; without
  `missing`, an `n` above the row count returns all rows *(own choice)*.
- On a grouped table the `slice_*` verbs return the rows group by group, in group
  order; each group's rows in that verb's own order. `where` keeps the table's row
  order; `arrange` sorts the whole table and ignores the groups unless
  `by_group = true` sorts by group first *(own choice)*.
- Groups are sorted by key; `group_by(…; sort = false)` keeps the order of first
  appearance.
- `distinct` keeps the first occurrence of each row, in the original order.
  `distinct(t, :a, :b)` returns those columns; `keep_all = true` keeps the rest.
- Joins keep the left table's row order; for each left row, matches come in the
  right table's order. Unmatched right rows (`right_join`, `full_join`) follow,
  in the right table's order.

### Lengths and types

- In `mutate`, a result of length 1 is repeated for every row; any other length
  that is not the table's (or group's) row count is an error showing both
  lengths *(own choice)*.
- A `mutate` result with an abstract element type is narrowed to the one
  concrete type it holds (plus `missing`). Results of different number types,
  from different groups or within one result, combine by the combine rule below;
  any other mix is an error naming the two clashing groups (or none on a table
  without groups). An empty result with no concrete type becomes a
  `Vector{Missing}` *(own choice)*.
- In `summarize`, each result must be a single value per group; otherwise the
  error suggests `mutate`. `summarize` returns an ungrouped `Table` (a
  `PanelTable` for panels, see below), with the group columns first
  *(own choice)*. A vector is not a single value, even of length 1; a result named
  like a group column, and a `summarize` with no specifications, are errors. A
  result column holds `missing` in its element type only if some group gave
  `missing` *(own choice)*.
- `summarize` on a table with no rows and no groups calls each function on the
  empty columns and returns one row; with groups it returns no rows. If a
  function fails on that empty input (such as `maximum`), the error names the
  specification and its column and suggests `init =`.
- No silent type conversions. Combining columns (`bind_rows`, `pivot_longer`,
  joins, `case_when`, `replace_missing`) follows one rule *(own choice)*:
  - integers combine to the wider integer type; a signed and an unsigned type
    combine to the smallest signed type that holds both, else it is an error
    (`UInt64` with `Int64` gives `Int128`; `UInt128` with a signed type is an
    error) *(own choice)*;
  - floats combine to the wider float;
  - integers and floats combine to a float of at least `Float64`
    (`Int64` with `Float32` gives `Float64`, not `Float32`); an integer that
    has no exact value in that float is an error *(own choice)*;
  - only the fixed-size numbers combine: `Int8`–`Int128`, `UInt8`–`UInt128`,
    `Float16`, `Float32`, `Float64`; `BigInt`, `BigFloat`, `Rational`, `Complex`
    and `Irrational` do not combine with other types (an error) *(own choice)*;
  - with a float present, every integer goes to the float, even a signed and
    unsigned pair that would not combine on its own (`UInt128`, `Int8` and
    `Float64` give `Float64`, each value checked for exactness) *(own choice)*;
  - `Bool` does not combine with numbers;
  - text types (`String`, `SubString`, the strings that CSV.jl and InlineStrings.jl give,
    any `AbstractString`) combine to `String`, which holds the same characters; `Char` and
    `Symbol` are not text *(own choice; a reader gives its own string type, so tables
    from two sources must combine)*;
  - any other mix (a `String` with an `Int`, say) is an error naming the column
    and both types.

### Names

- Duplicate column names are an error.
- In joins, non-key columns that exist on both sides get the suffixes
  `suffix = ("_x", "_y")` *(own choice)*.
- `bind_cols` with a duplicate name is an error.
- `rename(t, new = :old)`; `var"new name" = :old` for names with spaces.

### Joins

- `by` is required: `by = :id`, `by = [:a, :b]`, or `by = [:a => :b]` when the
  key has a different name on the right. Without it the error lists the columns
  the two tables share *(own choice: no silent natural join)*. A column name
  twice in `by`, or a name that a table lacks, is an error naming the table and
  its columns.
- **Matching.** Keys are equal as `isequal` says (see Missing values): a
  `missing` key matches nothing unless `match_missing = true`, `NaN` matches
  `NaN`, `-0.0` matches `0.0` (equal by IEEE 754; Goldberg, 1991). A key that
  is a `Vector{Any}` is compared by `isequal` too, so `1` matches `1.0`.
- **Key types.** The two key columns of a pair combine by the rule in Lengths and
  types: `Int` with `Float64` is `Float64` and an integer without an exact
  `Float64` is an error (a silent rounding would match unequal numbers); `Bool`,
  `Symbol`, and text with numbers do not combine. Two different text types
  (`String`, `SubString`, the strings that CSV.jl and InlineStrings.jl give)
  combine to `String`, as everywhere.
- **Many-to-many joins must be declared.** By default a join where a key value
  is duplicated on both sides is an error showing one such key, because it
  multiplies rows, a common source of silently wrong results. Declare
  `relationship = :many_to_many` to allow it, which is unchecked.
- **Declared relationships.** `:one_to_one`, `:one_to_many` and `:many_to_one`
  (the cardinalities of Chen, 1976) are checked against the whole key column of
  the table that is called one (the first word is the left table:
  `:one_to_many` needs unique left keys), whether
  or not a row finds a match, as pandas and polars check `validate` *(own
  choice; dplyr checks only the matched rows)*. Rows with a `missing` key do not
  count unless `match_missing = true`.
- Output columns: the left table's columns, then the right table's non-key
  columns. Key columns appear once, under the left names. `semi_join` and
  `anti_join` return the left columns only and take neither `relationship` nor
  `suffix`.
- **Key column type.** The combined type of the pair; it holds `missing` when
  either column can, except in an `inner_join` that does not match `missing`,
  where no row has a missing key. A row that matches keeps the left value; an
  unmatched row of `y` in `right_join` and `full_join` has its own key.
- **Types decide, not values.** A column of `y` in `left_join` and `full_join`,
  and a column of `x` in `right_join` and `full_join`, is `Union{Missing,T}`
  whether or not a row is unmatched, so the schema does not depend on the data
  (SQL's rule; pandas changes the dtype by the data, polars keeps null in every
  type) *(own choice)*. The left columns and the key columns of `x` are shared
  with the input when the rows are unchanged, as the Memory rules say.
- **Suffixes.** A non-key column of `x` that a non-key column of `y` also has gets
  `suffix[1]`; a non-key column of `y` that any column of `x` has, a key
  included, gets `suffix[2]`. Two columns with one name after that are an error,
  as in pandas and polars, never silently repaired *(own choice; dplyr appends
  more suffixes)*. `suffix = ("", "_y")` leaves the left names as they are.
- **Order.** See Order: left order, the matches of a row in right order, then
  the unmatched rows of `y` in right order. `cross_join` goes through `x`, and
  for each row through `y`.
- **Grouped `x`.** `inner_join`, `left_join`, `semi_join` and `anti_join` keep
  the groups and the group columns; `right_join`, `full_join` and `cross_join`
  are errors that say to call `ungroup` first, because a new row has no group.
  A grouped `y` is a plain table.
- **`cross_join`** takes `suffix` and no key. The result must fit in memory: when
  `rows * 8 * (columns + 2)` exceeds `Sys.total_memory()` it is an error before
  anything is allocated, also for a many-to-many join, naming the size and
  suggesting a key, a filter or `semi_join` *(own choice; a result that kills
  the process is the worst error)*.
- **`anti_join`** is `NOT EXISTS`, not `NOT IN`; see Missing values.

### Combining tables

- **`bind_rows`** stacks tables (`UNION ALL`) and matches columns by name, never by
  position; the same names in another order are no error. The result has the columns in
  order of first appearance: the first table's, then each new name. A column that a table
  lacks is `missing` there, and its type is `Union{Missing,T}` whenever a table lacks it,
  with or without rows: the types decide, not the values, as in joins (pandas turns an
  integer column into floats when a table lacks it; polars and SQL keep the type and add
  null). The columns of one name combine by the rule in Lengths and types. A column that
  is all `missing` (`Vector{Missing}`) takes the type of the others (polars refuses a null
  column with an integer one). A table with no rows still counts for the types; a table
  with no columns carries nothing and is skipped *(own choice)*.
- **`id = :source`** adds a first column that names the table of each row, as a `String`:
  the position (`"1"`, `"2"`) or the name given as `name = t`, as dplyr does. One type,
  because the pipe form gives the left table no name, so positions and names mix. An `id`
  that is the name of a column is an error, where dplyr replaces the data column without a
  word; so are table names without an `id`, and two tables with one label *(own choice)*.
  A table cannot be called `id`.
- **No tables** is an error (pandas and polars refuse it; dplyr returns an empty table),
  so that an empty list of parts does not become an empty table unseen *(own choice)*.
- **Groups.** A `GroupedTable` among the inputs of `bind_rows` or a set operation is an
  error that says `ungroup` first, as for `right_join`: new rows have no group *(own
  choice; dplyr keeps the groups of the first table)*. `bind_cols` keeps the groups of its
  first table when it is not a panel, since its rows do not change; later tables are used
  as plain tables.
- **Panels.** `bind_rows` of panels with the same id and time columns is a panel: the rows
  are put in panel order and a repeated (id, time) pair is an error that names the pair
  and its two rows, counted from the first table. A panel with a plain table, or panels
  with other id or time columns, is an error that says `as_table` first, rather than a
  plain table in silence *(own choice)*. `bind_cols` with a panel among its inputs (also a
  grouped panel) is an error: it pairs rows by position, but a panel keeps its rows sorted
  by id and time, so the rows of another table may not line up, and nothing can detect it.
  The error names the fix, `left_join` by the id and time columns, or `as_table` first when
  the rows are known to line up *(own choice; the maintainer, 2026-12-08)*. The set
  operations return a plain `Table`.
- **`bind_cols`** pairs rows by position and needs equal row counts; the error shows the
  count of each table. It never recycles one row (dplyr does) or pads (pandas does): a
  silent pairing of unrelated rows is the worst result. A duplicate name is an error
  naming both tables, where dplyr renames and pandas keeps both. The columns are shared
  with the inputs. A table with no columns is skipped (it has no rows to pair).
- **Set operations** (`union`, `intersect`, `setdiff`, also `∪` and `∩`) work on whole
  rows and give distinct rows, as SQL's `UNION`, `INTERSECT` and `EXCEPT` and as Julia's
  own functions do for vectors: a row repeated within a table counts once, and `bind_rows`
  is the way to keep every row (`UNION ALL`). Rows are equal as in Key equality: `missing`
  is one value (SQL, dplyr, pandas and polars agree), `NaN` equals `NaN`, `-0.0` equals
  `0.0`. The rows keep the order of first appearance, the rows of `x` before those of `y`
  (SQL leaves the order open and returns sorted rows in SQLite). Columns are matched by
  name, in any order, and the result has the order of `x`; SQL matches by position, which
  pairs unrelated columns when two queries list them in another order. Different names are
  an error that lists the difference. The two columns of a name combine as in `bind_rows`,
  so the result has the types of `bind_rows(x, y)` for all three operations, whatever the
  rows are, and a column that may hold `missing` in `y` may in the result of `setdiff`
  *(own choice)*. Exactly two tables are taken: one is an error, and more is an error that
  shows the chain. `x` must be a TableOps table, `y` may be any Tables.jl table. There is
  no pipe form (see The three forms).

### Memory

Verbs never modify their input. Unchanged columns are shared with the input
rather than copied (`select` copies nothing; `mutate` creates only the new
columns). Consequence, documented: changing a source vector in place afterwards
also changes the table; `copy(t)` gives a table whose columns are independent of
the source (a shallow copy; see Core types).

### Randomness

`slice_sample(t; n, rng)` requires `rng`, so every sample can be reproduced
*(own choice; also avoids a dependency on Random)*.

## Panels

```julia
p = PanelTable(dt; id = :store, time = :date)     # id may be [:store, :region]
p |> @mutate(prev = lag(sales), avg7 = rolling_mean(sales, 7))
p |> group_by(:region) |> summarize(sales = sum(sales))   # new panel, id = :region
```

- **Construction**, `PanelTable(x; id = Symbol[], time)`, takes any Tables.jl table and
  sorts the rows by id, in the order of `group_by`, then by time. The input is not
  changed; an input that is already in that order shares its columns. It is an error if a
  pair (id, time) occurs twice (the message shows the first, with both row numbers), if
  `time` holds `missing` or `NaN`, if an id column holds `missing` or only `missing` (a
  series with no id would merge unrelated rows; the message names the fixes: `where` to
  drop those rows, `coalesce` to give them an id) *(own choice; tsibble accepts a missing
  key)*, if an id column has no order, or if `time` is not a number or a date: `Int`,
  `Float64`, `Date`, `DateTime` and the like are times, text, `Bool`, `Symbol` and `Char`
  are not (tsibble refuses text too). Dates is not a dependency: a time needs only
  `isless`. `-0.0` and `0.0` are one time, as in every key. No id column means one
  series. Gaps are allowed; they are never filled automatically. A panel shares its
  columns like a `Table`, so changing an id or time column in place (in the source, or
  through `p.col[i] = …`) leaves its series index stale; change them with `mutate`, or
  call `copy` first.
- **Gaps** are explicit: `has_gaps(p; step)` and `fill_gaps(p; step, fill)`.
  `step` is required and given by the user (`Day(1)`, `Month(1)`, `1`); it must move time
  forward and be of the time's own kind (`Day(1)` is no step for numbers). The regular
  grid of a series is `t0 + k * step` for `k = 0, 1, …`, from the series's own first
  time to its own last (not repeated `+`, which would drift on month ends); only `+`, `*`
  with an integer, `isless` and `isequal` are used, so `Dates` is not a dependency
  (integer times and steps are added in `Int128`, so nothing wraps, and the rows to add
  are counted in `Int128`). Consecutive grid points must strictly increase: a step below
  the precision of float times (a float step must be at least twice the spacing of the
  floats at the times of the series: `1.25` is too small at `1e16`) or a time of day that
  wraps at midnight is an error; for a time of day (`Time`) the step must be less than
  one day, and `DateTime` serves longer steps and series that cross days. A grid time
  that its column's type holds only by rounding (`Float32`) is an error too. A time that
  is not on the grid is an error, because no step describes the series *(own choice;
  tsibble guesses one interval for the whole table)*: a month-end series is on the grid
  of `Month(1)` only if it starts on a 31st (or store the first day of each month), and
  floats with a fractional step have rounding error.
  `has_gaps` gives one `Bool` for the panel. `fill_gaps` adds a row for every missing
  grid point, with the id of its series, the grid time and `missing` elsewhere, or the
  value that `fill = (x = 0,)` gives, joined to the column's type by the combine rule;
  a fill for an id or time column or an unknown column is an error (tsibble ignores the
  key and index); a column without a fill value becomes `Union{Missing,T}`; if nothing is
  missing the panel is returned unchanged. A grouped panel is refused, as its new rows
  would have no group. The rows to add are limited by the memory of the machine.
- **An ungrouped panel runs the specs of `mutate` and `where` per series**, as if grouped
  by its id, in time order: `lag`, `cumsum`, rolling windows and any function a user
  writes see one series at a time and never cross series (tsibble does not: its `lag`
  crosses series unless grouped by key). To compute across series, the user groups
  explicitly or calls `as_table` first. The row verbs that run no spec (`slice_*`,
  `distinct`, `tally`) work on the whole panel, and per group on a grouped one, as
  on a plain table *(own choice)*; for one row per series write `group_by(p, :store) |>
  slice_head(n = 1)`.
- **`group_by` on a panel** is always allowed and keeps the panel. Specs then
  run per group. When the groups mix several series (for example grouping by
  `:region` when the id is `:store`), a window helper (`window_function(f)` is
  true) is an error in `mutate`, `where` and `summarize`: lags must not cross series, so
  the message names the group, two of its series and the fix, grouping by the id as well
  or summarizing to the new level first (`summarize` checks the groups it uses: the keys
  and the time column). The check reads the function of a spec (`:x => lag`), the
  functions that a macro expression calls (`@mutate(g, d = x - lag(x))`, the value of an
  interpolated `$f`, and a function after a pipe, `x |> lag`), the helpers it passes as
  a value (`map(lag, …)`, `lag ∘ f`, a local alias) and the functions of an `across`; a
  composition `lag ∘ f` and `Base.Fix1`/`Fix2` of a window helper are window helpers; a
  group with the id columns among its keys is never mixed and costs nothing. A user
  function that is not marked as a window function cannot be detected (`x -> lag(x)`
  runs, and so does a lambda given as a spec function or to `across`, while a lambda
  inside a macro expression is read), and neither is a helper stored inside a container
  in a variable (`fs = (lag,); fs[1](x)`); the docs say so and recommend the window
  helpers. A window helper is one whose value in a row depends on the order of the
  rows (`lag`, `lead`, the `rolling_*` functions and `rolling`), so `window_function`
  is true for those only; the ranks depend on the values of the group and break ties by
  the fixed panel order, so a cross-sectional rank (`group_by(p, :date)`, then
  `min_rank`) is allowed *(own choice)*.
- **`summarize` on a panel** summarizes per group *and per time point*. The
  result is a new `PanelTable` whose id is the group columns other than the time
  column (no groups: a single series), with the id columns first, then the time, then
  the results. Grouping by the time column alone gives a single series. A group column
  with `missing` is an error, as a panel id cannot hold it. For one row per series over
  the whole period, the user writes `as_table(p) |> group_by(:store) |> summarize(…)`.
- **The general rule:** a verb returns a `PanelTable` when its result still has
  the id and time columns unchanged and every (id, time) pair is still unique.
  Verbs that can duplicate rows (`slice(p, [1, 1])`, `slice_sample(…; replace = true)`,
  joins, `bind_rows`) check uniqueness again and raise an error naming the duplicate
  and the fix (in a join, the (id, time) pair and the row that repeats). The
  rows of a panel stay in id-then-time order, so `slice`, `slice_min`,
  `slice_max` and `slice_sample` return the chosen rows in that order, not ranked or
  shuffled *(own choice; a panel never holds its rows in another order)*.
- **Errors at the verb that would break the panel**, naming the fix
  (`as_table(p)` first): `select` or `distinct` without the id or time columns, a
  `mutate`, `separate` or `unite` that overwrites or removes them, and
  `arrange`; and `bind_cols` with any panel among its inputs (its rows are paired by
  position, a panel's rows are sorted, so another table may not line up: the fix is
  `left_join` by the id and time columns, or `as_table(p)` first). `rename` (also
  `select(new = :id)`) of an id or time column updates the panel.
- **Verbs that keep the panel:** `where`, `mutate`, `relocate`, `slice_*`,
  `distinct`, `select`, `separate`, `unite`, `drop_missing`,
  `replace_missing`, `fill_missing`, `inner_join`, `left_join`, `semi_join`,
  `anti_join`, `bind_rows` of panels with the same id and time, and `fill_gaps`.
- **Verbs that return a plain `Table`:** `right_join`, `full_join`,
  `cross_join`, the set operations, `pivot_longer`, `pivot_wider`, `complete`
  (use `fill_gaps` for time), `tally`, `nest`, `unnest`, `as_table`.
- **No warnings.** Every problem is an error at the point where it happens;
  correct code runs without noise.

`panel_id(p)` and `panel_time(p)` are the public accessors other packages (such
as MachineLearningForecast.jl or Durbyn.jl, through a package extension) can use
later.

## Reshaping, missing values, nesting

- `pivot_longer(t, cols; names_to = :name, values_to = :value, drop_missing = false)`.
- `pivot_wider(t; names_from, values_from, id_cols = everything else, values_fill = missing, values_fn = nothing)`.
  A duplicated (id, name) pair is an error showing it, unless `values_fn` (for
  example `sum`) says how to combine.
- `separate(t, col; into, delim, remove = true)`: a value with the wrong number of
  pieces is an error showing the row, unless `too_few = :missing` or
  `too_many = :merge` / `:drop` is given.
- `unite(t, new, cols...; sep = "_", remove = true, skip_missing = false)`: with a
  `missing` piece the result is `missing` unless `skip_missing = true`.
- `drop_missing(t, cols...)` (all columns if none given),
  `replace_missing(t; col = value, …)`,
  `fill_missing(t, cols...; direction = :down)` (`:up`, `:downup`, `:updown`),
  per group or per series.
- `complete(t, cols...; fill = (;))` adds every combination of the distinct
  values of `cols` that is absent, with `missing` (or `fill`) elsewhere.
- `nest(gt; name = :data)` turns each group into one row with a `Table` column;
  `unnest(t, :data)` reverses it.

## Windows

`rolling_sum`, `rolling_mean`, `rolling_min`, `rolling_max`, `rolling_var`, `rolling_std`
and `rolling(f, x, k)` are functions of whole columns: a grouped `mutate` runs them once
per group and a panel once per series, so a window never crosses a group or a series.
Each is a window helper (`window_function` is `true`), because its value in a row depends
on the order of the rows. The rule for every result is that it equals the direct
computation of the function on the window: `isequal` where the arithmetic is exact
(integers, minima, maxima, `missing`, `NaN`), and within a stated bound of the exact value
for floating-point sums and variances.

- **Trailing windows.** The value at row `i` uses rows `i-k+1` to `i`. The first `k-1`
  rows are `missing`, because their window is not full, unless `partial = true`, which
  uses the rows there are (SQL `ROWS BETWEEN k-1 PRECEDING AND CURRENT ROW`; pandas
  `min_periods = 1`, polars `min_samples = 1`). A mean divides by the rows the window has.
  For a window that ends before the current row (forecasting features) the user applies
  `lag`.
- **`k`** is an integer of at least 1; `Bool`, a float (even `2.0`), `missing` and any other
  type are errors, and so are 0 and negative values: a window holds the current row, and
  a window of no rows has no minimum or mean (pandas and polars accept 0 and return
  sums of nothing) *(own choice)*. `k = 1` is the row alone. A `k` above the length of the
  column (or of a group) is not an error, because groups shorter than `k` are routine: no
  window is full, so the result is `missing` unless `partial = true`.
- **`missing` and `NaN` propagate.** A window that holds a `missing` gives `missing`, also
  with `partial = true`; the first full window after it is exact again. A `NaN` gives
  `NaN` in sum, mean, variance, minimum and maximum, as Julia's `sum`, `minimum` and
  `var` do. Nothing is skipped silently: SQL's window `SUM` skips `NULL`, while pandas and
  polars with their default minimum number of observations, and slider with
  `.complete = TRUE`, give a missing result, as here (pandas treats `NaN` as missing,
  which Julia does not). To skip, the user writes `rolling(w -> sum(skipmissing(w)), x, k)`.
- **Types.** `x` holds `Bool`, `Int8`–`Int64`, `UInt8`–`UInt64`, `Float16`, `Float32` or
  `Float64`, with or without `missing` (`rolling_min` and `rolling_max` take any element
  type that `isless` compares, strings and dates included); any other type is an error that
  names `rolling(f, x, k)`, which takes any type *(own choice)*. The result type is decided
  by the types, not the values, as for `lag`: `Union{Missing,T}` when `x` can hold
  `missing` or `partial = false` (even if `k = 1`, so that the type does not depend on `k`),
  else `T`; a column of only `missing` gives `Vector{Missing}`. `rolling_sum` has the type
  of `sum` (`Int` for `Bool` and the integers, `UInt` for unsigned ones, the float type for
  floats), `rolling_mean`, `rolling_var` and `rolling_std` the float type of `x`
  (`Float64` for integers), `rolling_min` and `rolling_max` the element type of `x`.
- **Integer sums are exact or an error.** Julia's `sum` wraps around on overflow and polars
  does the same in its rolling sum; pandas turns integers into floats; SQLite stops with
  "integer overflow". Here the sum is kept in 128 bits and a window sum that does not fit
  the result type is an `ArgumentError` naming the window and the fix (convert to `Float64`)
  *(own choice, as SQL)*.
- **Floating-point sums** are a running sum with compensation (Neumaier 1974), kept for
  the finite values only; `NaN`, `Inf` and `-Inf` are counted as they enter and leave, so a
  window that holds a `NaN` gives `NaN`, one that holds `Inf` and `-Inf` gives `NaN`, one
  with only `Inf` gives `Inf`, and the window after they have left is exact again (a plain
  running sum turns `Inf - Inf` into `NaN` for good). Every `k` rows, and whenever the
  running sum is not finite, the sum is recomputed from the window, so the error never
  grows with the length of the series. The compensation is itself kept as a sum of two
  floats, and a bound on the rounding left in its second part is kept as well: the sum is
  recomputed when that bound passes `eps/2` of the result, so a large value that left a
  few rows ago cannot swamp a small window sum, and a series that repeats with a period
  that sums to zero (seasonal factors, a sine wave) still costs O(n), not O(n k). The
  exception is a window whose sum cancels to (nearly) zero while mixing very different
  scales (amounts of `1e8` and `1e-4` that are later reversed): the bound may not be met
  and the sum is recomputed, O(k) for each such window, so O(n k) at worst (measured: 8 s
  for 10^6 rows and `k = 4800`). Realistic data such as prices, seasonal factors,
  differenced series and sparse ledgers stays O(n).
  Against the exact sum the result is within `4 eps` of the sum of the absolute values of
  the window in the tests (the error of a direct `sum` is of that size); a large value
  that has left the window leaves no trace, where pandas and polars, run on a series with
  `1e12` spikes among values near 1, gave relative errors above 1 in the quiet windows
  (the rounding of the spike).
  A window sum of zero is `0.0`, never `-0.0`, where `sum([-0.0, -0.0])` is `-0.0` (the
  two are `==`) *(own choice)*.
  Float32 and Float16 are summed in `Float64` and rounded once. A partial sum that
  overflows does not make the result `Inf`: when the running sum is not finite, the window
  is summed again with its values scaled down by a power of two, so a sum that fits gives
  a finite result. `Inf` or `-Inf` appears when the exact sum is within about one unit in
  the last place of `floatmax` or beyond, as IEEE 754 overflow does at that threshold; the
  plain `sum` of such a window, which adds left to right, can give `Inf` for a finite sum
  *(own choice)*.
  The mean is that sum divided by the row count, and is within `4 eps` of the sum of the
  absolute values of the window divided by the row count when the window's sum is finite (a
  result in a subnormal or `Float16` range is limited by the precision of its type). A
  window whose sum overflows gives `Inf`, as `Statistics.mean([M, M, M])` with
  `M = floatmax()` does, even when the mean would fit *(own choice)*.
- **Minimum and maximum** keep a queue of candidates (a monotonic queue, Lemire 2006), so
  the cost is O(n) whatever `k` is and no window is allocated. The order is `isless`
  with `NaN` taken out: a window with a `NaN` gives `NaN`, as `minimum` and `maximum`
  do (and pandas and polars); `-0.0` is smaller than `0.0`, as `minimum` and `maximum` say
  (pandas and polars give either, by position) *(own choice)*. A type without order is an
  error.
- **Variance and standard deviation** are the sample variance, divisor `n - 1`, as
  `Statistics.var`. A window of one row (`k = 1`, or the first row of a `partial` window)
  gives `NaN`, as `var([5.0])`: the variance of one value is not defined, and the answer is
  not `missing`, which would mean a value is absent *(own choice; pandas and polars give a
  missing value, SQL `VAR_SAMP` gives `NULL`)*. A window that holds `NaN`, `Inf` or `-Inf`
  gives `NaN`. The algorithm is Welford's update (1962) in both directions, on values
  shifted by a recent mean of the window, with a running bound on its own rounding
  error (Higham 2002, running error analysis); where the bound passes `1e-11` of the
  variance (a large value that has just left, equal values, a mean that moves quickly) the
  window is recomputed with the corrected two-pass formula (Chan, Golub and LeVeque 1983).
  Results are within `1e-10` of the exact variance, relative, in the tests (offset `1e9`
  with noise `1e-3`, spikes of `1e16`, trends); pandas and polars were observed to lose up
  to `5e-4` on the offset data, and `Statistics.var` of a window loses about `1e-5` there,
  so the tests compare with the exact variance (a high-precision two-pass computation
  written in the test) and, on well-conditioned data, with `Statistics.var`. A result is
  never negative; a window of equal values gives exactly `0.0` where `var` gives a rounding
  residue such as `3e-31`.
- **`rolling(f, x, k)`** calls `f` on each window as a plain `Vector` (a copy that is
  refilled for every row, so `f` can neither damage `x` nor keep the window; a function
  whose name ends in `!` is refused as in a specification). `f` sees the `missing` values
  and decides what to do with them, and gets the shorter windows with `partial = true`. It
  must return one value per window; a vector, a table, a tuple or other value that is not
  a single value, and `nothing`, are errors naming the row. The results combine as in
  `mutate`: integers with floats make floats, `missing` adds `Missing`, any other mix is
  an error; a result with no value is a `Vector{Missing}`. It costs `f` plus a copy of the
  window per row.
- **Groups and panels.** Groups and series shorter than `k` give `missing` (or the partial
  windows). Over a group that mixes several series of a panel the window functions are
  refused by the check described under Panels. A row window is a window of periods only
  if the series has no gaps: on a series with gaps, `rolling_mean(x, 7)` averages the
  last seven rows, which may span more than seven periods, the same as `lag` takes the
  row before and not the period before. Time is never guessed: the user writes the gaps
  with `fill_gaps` and a window that holds a filled row is `missing` (tsibble's route:
  `fill_gaps` and then a window; pandas, polars and slider's `slide_index` have windows
  given in time units, `"7D"`, which would be new API, a time unit for every kind of time
  column and a rule for rows with the same time; they are not needed for a correct
  result and are left for later) *(own choice)*.
- **Performance.** Minimum and maximum are O(n), and so are sum and mean on realistic data
  (O(n k) at worst, see above), with one allocation of the result; variance and standard
  deviation are O(n) plus an O(k) recomputation for the windows where the error bound asks
  for it, which on data with offset or trend is a few windows in a thousand.
  `bench/window.jl` measures all of them from 10⁴ to 10⁶ rows.

## Errors

Every check throws an `ArgumentError` that states:

1. what was wrong, in which verb,
2. the offending value,
3. the valid options or the fix, kept separate from the explanation.

"Did you mean `revenue`?" is added only when exactly one column name is a close
match (small edit distance); a guessed fix that is wrong misleads more than no
fix. TableOps never prints warnings.

## Performance

### Targets

Measured on a 2-core machine, for the common verbs; a release must meet them.

| What | Target |
|---|---|
| `using TableOps` | under 0.5 s |
| first call of a typical chain | under 1 s |
| one verb on up to 1 million rows, compiled | under 100 ms |
| against DataFrames.jl on the same task | not slower |

Delays above about 100 ms are noticeable, and an added 500 ms per operation
measurably reduces how much people explore their data.

### How

- **Function barriers.** The table is untyped; every inner loop is a separate
  function that receives concrete column types and is type-stable (checked with
  `@inferred` in the tests).
- **Key encoding.** Each key column is encoded once into integer codes (a hash
  map in general, a direct lookup for small integer ranges). Several keys
  combine into one integer when the product of their cardinalities fits,
  otherwise into a hashed tuple of codes. A counting pass then orders the rows by
  group in O(n); only the distinct keys are sorted.
- **Single-pass reductions.** `length` (and `n()`), `n_distinct`, `first` and
  `last`, and for numbers `minimum`, `maximum` and the `sum` of `Bool` and
  integers, run in one pass over the rows into per-group results. Any other
  function of one column, a floating-point `sum`, `mean` or `var` included, is
  called once per group on a view of that group's values, in a type-stable loop.
  Either way the result is the value (`isequal`) and type of calling the function
  on each group. A new fast path is one method of `grouped_reduce`.
- **Gather once.** `where`, `slice_*` and joins build a row index first, then
  copy each column once; no verb iterates rows as `NamedTuple`s.
- **Joins** are hash joins on the encoded keys, built on the smaller table
  (Shapiro, 1986; Graefe, 1993). Each key column becomes dense integer codes, 0
  for a key that cannot match; integer columns whose range is small use a direct
  table, the others a `Dict`; two columns merge into one code, and a pair whose
  product would overflow uses a tuple `Dict`. The one table is built once and the
  other probed, in a single thread: a shared, non-partitioned table is
  competitive with partitioned joins on one machine (Blanas et al., 2011), and
  partitioning, which wins on many cores (Schuh et al., 2016), waits for the
  threading phase.
- **Combining.** `bind_rows` allocates each result column once and copies the inputs into
  it; the set operations stack the two tables, encode the rows once with the key encoder,
  and read the first row of each group, so they cost O(n + m) whatever the key types.
- **Sorting** uses Julia's stable `sortperm`; several keys are encoded first.
- **Threads** are used only when Julia has more than one and the input is large.
  Results are identical for every thread count: chunk sizes are fixed and
  partial results combine in a fixed order.
- **Load time.** Tables.jl only; plain `precompile` statements for the common
  column types (`Int`, `Float64`, `String`, `Bool` and their `missing` unions);
  no method definitions that invalidate other code.

### Benchmarks

`bench/` has its own environment (BenchmarkTools, DataFrames, CSV, Arrow), so
none of these become package dependencies. Synthetic tables from 10³ to 10⁷
rows; load time, first-call time, run time and allocations; results in
`bench/results.md`, rerun before each release and after every change aimed at
speed.

## Extending TableOps

Extension is by adding methods, never by branching on a mode string; keyword
options only choose among the documented behaviours of a verb.

- **New column picker:** a subtype of `AbstractSelector` with a
  `resolve(selector, t)` method that returns the picked names; it may look at
  the names and the column types of the table `t`.
- **New window helper:** a function of a whole column. It already runs per group and per
  series, because every specification does. If its value in a row depends on the order of
  the rows (the row before or after, as in `lag`), a method `window_function(::typeof(f))
  = true` marks it so that a panel can refuse it over groups that mix series; a function
  of the values only, such as a rank, needs no method.
- **New fast reduction:** a `grouped_reduce(::typeof(f), column, groups)` method;
  `summarize(:x => f)` then uses it.
- **New table types** from other packages: methods for `Table`, `GroupedTable` or
  `PanelTable`, or any Tables.jl table, which already works as input.

## Testing

- `Test.jl`, one `test_<topic>.jl` per source file (plus `test_compat.jl`
  and the shared `checks.jl`), all included from
  `test/runtests.jl` inside one `@testset`, then Aqua.jl. Random inputs use
  StableRNGs.
- Expected outputs are small tables written by hand in the tests. No other
  software is run to produce them.
- Every verb: the normal case; edge cases (no rows, no columns, one row,
  `missing`, `NaN`, a column that is all `missing`, Unicode names and names with
  spaces, wrong input types); every `ArgumentError` with `@test_throws` and its
  message.
- Shared checks for every verb: function, pipe and macro forms agree; ungrouped,
  grouped and panel behaviour as specified; the input is unchanged; result
  columns have concrete element types; inner functions pass `@inferred`.
- Fast paths are checked on random tables against a deliberately simple
  reference written in the test (a loop and a `Dict`); the same comparison checks
  that one and several threads give identical results.
- Compatibility: input from and output to `NamedTuple` tables, row tables, CSV,
  Arrow and DataFrames (test-only dependencies).
- The full suite on Julia 1.10 and the latest release, and the docs build
  (doctests and `checkdocs = :exports`), before every commit.

## References

Used to verify the decisions above.

- Wickham, H. (2014). Tidy data. *Journal of Statistical Software* 59(10).
  doi:10.18637/jss.v059.i10
- Wickham, H. (2011). The split-apply-combine strategy for data analysis.
  *Journal of Statistical Software* 40(1). doi:10.18637/jss.v040.i01
- Petersohn, D. et al. (2020). Towards scalable dataframe systems. *PVLDB*
  13(12). doi:10.14778/3407790.3407807
- Wang, E., Cook, D. & Hyndman, R. J. (2020). A new tidy data structure to
  support exploration and modeling of temporal data. *JCGS* 29(3).
  doi:10.1080/10618600.2019.1695624
- Rubin, D. B. (1976). Inference and missing data. *Biometrika* 63(3).
  doi:10.1093/biomet/63.3.581
- Libkin, L. (2016). SQL's three-valued logic and certain answers. *ACM TODS*
  41(1). doi:10.1145/2877206
- Libkin, L. & Peterfreund, L. (2023). SQL nulls and two-valued logic. *PODS*.
  doi:10.1145/3584372.3588661
- Toussaint, E., Guagliardo, P., Libkin, L. & Sequeda, J. (2022). Troubles with
  nulls, views from the users. *PVLDB* 15(11). doi:10.14778/3551793.3551818
- Brass, S. & Goldberg, C. (2006). Semantic errors in SQL queries: a quite
  complete list. *J. Systems and Software* 79(5). doi:10.1016/j.jss.2005.06.028
- Graefe, G. (1993). Query evaluation techniques for large databases. *ACM
  Computing Surveys* 25(2), 73-169. doi:10.1145/152610.152611
- IEEE Std 754-2019, IEEE Standard for Floating-Point Arithmetic.
  doi:10.1109/IEEESTD.2019.8766229
- Galappaththi, A., Nadi, S. & Treude, C. (2024). An empirical study of API
  misuses of data-centric libraries. *ESEM*. doi:10.1145/3674805.3686685
- Piccioni, M., Furia, C. A. & Meyer, B. (2013). An empirical study of API
  usability. *ESEM*. doi:10.1109/ESEM.2013.14
- Barik, T., Ford, D., Murphy-Hill, E. & Parnin, C. (2018). How should compilers
  explain problems to developers? *ESEC/FSE*. doi:10.1145/3236024.3236040
- Marceau, G., Fisler, K. & Krishnamurthi, S. (2011). Mind your language: on
  novices' interactions with error messages. *Onward!*
  doi:10.1145/2048237.2048241
- Anderson, B. B. et al. (2015). How polymorphic warnings reduce habituation in
  the brain. *CHI*. doi:10.1145/2702123.2702322
- Johnson, E. J. & Goldstein, D. (2003). Do defaults save lives? *Science*
  302(5649). doi:10.1126/science.1091721
- Card, S. K., Robertson, G. G. & Mackinlay, J. D. (1991). The information
  visualizer, an information workspace. *CHI*. doi:10.1145/108844.108874
- Liu, Z. & Heer, J. (2014). The effects of interactive latency on exploratory
  visual analysis. *IEEE TVCG* 20(12). doi:10.1109/TVCG.2014.2346452
- Kaufman, S., Rosset, S., Perlich, C. & Stitelman, O. (2012). Leakage in data mining:
  formulation, detection, and avoidance. *ACM TKDD* 6(4), article 15.
  doi:10.1145/2382577.2382579
- Shapiro, L. D. (1986). Join processing in database systems with large main
  memories. *ACM TODS* 11(3), 239-264. doi:10.1145/6314.6315
- Blanas, S., Li, Y. & Patel, J. M. (2011). Design and evaluation of main memory hash
  join algorithms for multi-core CPUs. *SIGMOD*. doi:10.1145/1989323.1989328
- Schuh, S., Chen, X. & Dittrich, J. (2016). An experimental comparison of thirteen
  relational equi-joins in main memory. *SIGMOD*, 1961-1976. doi:10.1145/2882903.2882917
- Chen, P. P. (1976). The entity-relationship model: toward a unified view of data.
  *ACM TODS* 1(1), 9-36. doi:10.1145/320434.320440
- Goldberg, D. (1991). What every computer scientist should know about floating-point
  arithmetic. *ACM Computing Surveys* 23(1), 5-48. doi:10.1145/103162.103163
- Leis, V., Kundhikanjana, K., Kemper, A. & Neumann, T. (2015). Efficient processing of
  window functions in analytical SQL queries. *PVLDB* 8(10), 1058-1069.
  doi:10.14778/2794367.2794375
- Neumaier, A. (1974). Rundungsfehleranalyse einiger Verfahren zur Summation endlicher
  Summen. *ZAMM* 54(1), 39-51. doi:10.1002/zamm.19740540106
- Welford, B. P. (1962). Note on a method for calculating corrected sums of squares and
  products. *Technometrics* 4(3), 419-420.
- Chan, T. F., Golub, G. H. & LeVeque, R. J. (1983). Algorithms for computing the sample
  variance: analysis and recommendations. *The American Statistician* 37(3), 242-247.
  doi:10.1080/00031305.1983.10483115
- Higham, N. J. (2002). *Accuracy and Stability of Numerical Algorithms*, 2nd ed. SIAM.
  doi:10.1137/1.9780898718027
- Lemire, D. (2006). Streaming maximum-minimum filter using no more than three comparisons
  per element. *Nordic Journal of Computing* 13(4), 328-339.
- Codd, E. F. (1970). A relational model of data for large shared data banks.
  *Communications of the ACM* 13(6), 377-387. doi:10.1145/362384.362685
- Libkin, L. & Wong, L. (1997). Query languages for bags and aggregate functions. *Journal
  of Computer and System Sciences* 55(2), 241-272. doi:10.1006/jcss.1997.1523

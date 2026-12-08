# Rolling windows

Functions of whole columns for `mutate`, `where` and `summarize`. The value in row `i` uses
the `k` rows that end at row `i` (a trailing window). On a grouped table each runs once per
group and on a panel once per series, so a window never crosses a group or a series. See the
[Design](design.md) for the rules.

| Function | Result for each window |
|---|---|
| [`rolling_sum`](@ref) | the sum |
| [`rolling_mean`](@ref) | the mean |
| [`rolling_min`](@ref), [`rolling_max`](@ref) | the smallest or largest value |
| [`rolling_var`](@ref), [`rolling_std`](@ref) | the sample variance or standard deviation |
| [`rolling`](@ref) | any function of the window's values |

```@docs
rolling_sum
rolling_mean
rolling_min
rolling_max
rolling_var
rolling_std
rolling
```

## Missing values

A window that holds a `missing` gives `missing`, and a `NaN` gives `NaN`: nothing is
skipped, as `sum` and `maximum` do not skip. A float window sum of zero is `0.0`, never
`-0.0` (`sum([-0.0, -0.0])` is `-0.0`; the two are `==`). To skip, say so with a function
of your own:

```jldoctest
julia> using TableOps

julia> x = [1.0, missing, 3.0, 4.0];

julia> rolling_sum(x, 2)
4-element Vector{Union{Missing, Float64}}:
  missing
  missing
  missing
 7.0

julia> rolling(w -> sum(skipmissing(w)), x, 2)
4-element Vector{Union{Missing, Float64}}:
  missing
 1.0
 3.0
 7.0
```

## Groups and series

```jldoctest
julia> using TableOps

julia> t = Table(; g = ["a", "a", "a", "b", "b"], x = [1.0, 2.0, 3.0, 10.0, 20.0]);

julia> @mutate(group_by(t, :g), m = rolling_mean(x, 2))
GroupedTable: 2 groups by g
5×3 Table
 g             x         m
 String  Float64  Float64?
 ─────────────────────────
 a           1.0   missing
 a           2.0       1.5
 a           3.0       2.5
 b          10.0   missing
 b          20.0      15.0
```

Every `rolling_*` function is a window helper (`window_function` is `true`), so over a
group that mixes several series of a panel, for example `group_by(p, :region)` when the id
is `:store`, `mutate`, `where` and `summarize` refuse it, naming the fix: group by the id
as well. The check sees `rolling_mean(x, 3)` in a macro expression,
`:x => Base.Fix2(rolling_mean, 3)` and the other forms [described for `lag`](panels.md); a
lambda such as `:x => (x -> rolling_mean(x, 3))` is not seen and runs, so prefer the forms
above.

## Series with gaps

A window of `k` rows is `k` periods only if no row is missing from the series. On a panel
with gaps, `rolling_mean(x, 2)` averages the two rows it has, which may be two days
apart. Time is never guessed: write the gaps explicitly with
[`fill_gaps`](@ref), and a window that holds a filled row is `missing`, so no
period is silently left out.

```jldoctest
julia> using TableOps

julia> p = PanelTable((store = ["A", "A", "A", "A"], day = [1, 2, 4, 5],
                       sales = [10.0, 20.0, 30.0, 40.0]); id = :store, time = :day);

julia> has_gaps(p; step = 1)
true

julia> mutate(p; avg = :sales => Base.Fix2(rolling_mean, 2))
PanelTable: 1 series by store, time day
4×4 Table
 store     day    sales       avg
 String  Int64  Float64  Float64?
 ────────────────────────────────
 A           1     10.0   missing
 A           2     20.0      15.0
 A           4     30.0      25.0
 A           5     40.0      35.0

julia> mutate(fill_gaps(p; step = 1); avg = :sales => Base.Fix2(rolling_mean, 2))
PanelTable: 1 series by store, time day
5×4 Table
 store     day     sales       avg
 String  Int64  Float64?  Float64?
 ─────────────────────────────────
 A           1      10.0   missing
 A           2      20.0      15.0
 A           3   missing   missing
 A           4      30.0   missing
 A           5      40.0      35.0
```

For a window that ends before the current row (a forecasting feature), combine with
[`lag`](@ref): `lag(rolling_mean(x, 7))`.

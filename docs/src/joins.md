# Joins

Combine two tables on a key. `x` is the left table and `y` the right one; both are any
Tables.jl tables, and the result is a [`Table`](@ref). The [Design](design.md) has the
rules.

| Function | Rows of the result |
|---|---|
| [`inner_join`](@ref) | the rows of `x` that have a match in `y` |
| [`left_join`](@ref) | every row of `x` |
| [`right_join`](@ref) | the matches, then the rows of `y` without a match |
| [`full_join`](@ref) | every row of `x`, then the rows of `y` without a match |
| [`semi_join`](@ref) | the rows of `x` that have a match, with the columns of `x` only |
| [`anti_join`](@ref) | the rows of `x` that have no match, with the columns of `x` only |
| [`cross_join`](@ref) | every row of `x` with every row of `y` |

```@docs
inner_join
left_join
right_join
full_join
semi_join
anti_join
cross_join
```

## Keys

`by` is required: `by = :id`, `by = [:a, :b]`, or `by = [:a => :b]` when the key has another
name in `y`. A `missing` key matches nothing unless `match_missing = true`. `NaN` matches
`NaN`, and `-0.0` matches `0.0`.

```jldoctest
julia> using TableOps

julia> x = Table(; k = [1, missing, 3], a = ["p", "q", "r"]);

julia> y = Table(; k = [missing, 3], b = [10, 30]);

julia> left_join(x, y; by = :k).b
3-element Vector{Union{Missing, Int64}}:
   missing
   missing
 30

julia> left_join(x, y; by = :k, match_missing = true).b
3-element Vector{Union{Missing, Int64}}:
   missing
 10
 30
```

Key columns of different number types are joined as `Float64` when one is an integer and the
other a float, and that is an error if an integer has no exact `Float64` (a silent rounding
would match the wrong rows). Texts of different types, such as `String` and a `SubString`,
are joined as `String`. Any other mix, such as `Bool` with `Int` or text with numbers, is an
error.

## Rows that repeat

A row of `x` with several matches is repeated, once for each. A key that occurs more than
once on both sides is an error unless you write `relationship = :many_to_many`, because
that product is rarely wanted:

```jldoctest
julia> using TableOps

julia> x = Table(; k = [1, 1], a = [1, 2]);

julia> y = Table(; k = [1, 1], b = [3, 4]);

julia> try
           inner_join(x, y; by = :k)
       catch err
           println(replace(err.msg, ". " => ".\n", ", or " => ",\nor "))
       end
inner_join: a key occurs more than once on both sides, so the join would multiply rows.
Got k = 1: 2 rows on the left, 2 rows on the right.
Declare relationship = :many_to_many if that is intended,
or make the keys of one side unique first (for example with distinct).
```

`:one_to_one`, `:one_to_many` and `:many_to_one` check that the keys of the side named
"one" are unique, in the whole table.

## Columns

The columns of `x` come first, then the columns of `y` that are not keys. A name in both
gets `suffix = ("_x", "_y")`. The columns of the side that may lack a match hold
`Union{Missing,T}` whatever the data (the type follows from the verb, as in SQL).

## Panels and groups

A [`PanelTable`](@ref) `x` stays a panel after `inner_join`, `left_join`, `semi_join` and
`anti_join`; `right_join`, `full_join` and `cross_join` return a plain `Table`. A
[`GroupedTable`](@ref) `x` keeps its groups in the same four; the others ask for
[`ungroup`](@ref) first. A grouped or panel `y` is used as a plain table.

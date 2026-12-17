# Vector helpers: functions of whole columns.

# A negative k would look the other way, so it is refused.
function _shiftk(verb::Symbol, other::Symbol, k)::Int
    (k isa Integer && !(k isa Bool)) || _argerror(verb, "k must be an integer", k,
        "Write $verb(x, 1) to shift by one row.")
    k < 0 && _argerror(verb, "k must not be negative", k,
        "A negative k would look the other way; write $other(x, $(-k)).")
    Int(min(k, typemax(Int)))
end

function _checkdefault(verb::Symbol, d)
    (d isa AbstractVector || d === nothing || _notvalue(d) || _istable(d)) &&
        _argerror(verb, "default must be a single value", d,
            "Write default = 0, or leave it out to use missing.")
end

# Same combine rule as mutate, so the types agree.
function _joined(verb::Symbol, what::String, A::Type, B::Type)::Type
    A === B && return A
    S = _combine(Type[A, B])
    S === nothing && _argerror(verb, "the values do not combine",
        Text("$what: $A and $B"),
        "Numbers combine with numbers and text with text; any other mix is an error. " *
        "Convert the values to one type first.")
    S
end

# Types alone decide, so the result type is inferred.
function _shiftT(verb::Symbol, ::Type{T}, ::Type{D}) where {T,D}
    D <: T && return T
    Missing <: D && return Union{Missing,T}
    U = nonmissingtype(T)
    U === Union{} && return T === Missing ? Union{Missing,D} : D
    S = D <: U ? U : _joined(verb, "the column and the default", U, D)
    Missing <: T ? Union{Missing,S} : S
end

function _shift(verb::Symbol, other::Symbol, x, k, default, back::Bool)
    x isa AbstractVector || _argerror(verb, "x must be a vector", x,
        "Pass a column, for example :x => $verb or $verb(t.x).")
    n = _shiftk(verb, other, k)
    _checkdefault(verb, default)
    R = _shiftT(verb, eltype(x), typeof(default))
    F = nonmissingtype(R)
    if F <: AbstractFloat
        _maybeint(eltype(x)) && _checkexact(verb, :x, F, x, nothing)
        _isexact(default, F) || _inexact(verb, :default, F, default, nothing)
    end
    _shiftfill(R, x, min(n, length(x)), default, back)
end

# Function barrier: concrete types in here.
function _shiftfill(::Type{R}, x::AbstractVector, k::Int, d,
                    back::Bool)::Vector{R} where {R}
    n = length(x)
    f = firstindex(x)
    dv = convert(R, d)
    out = Vector{R}(undef, n)
    for i in 1:n
        j = back ? i - k : i + k
        out[i] = 1 <= j <= n ? x[f + j - 1] : dv
    end
    out
end

"""
    lag(x, k = 1; default = missing)

The values of the vector `x` moved `k` rows down: row `i` of the result is `x[i - k]`,
and the first `k` rows are `default`. `k = 0` gives a copy of `x`, and a `k` of at least
`length(x)` gives only `default`. A negative `k` is an error, because it would look ahead;
write [`lead`](@ref). `default` is one value. The result has the type that the values of
`x` and `default` combine to (see [`mutate`](@ref)): a `missing` default makes it
`Union{Missing,T}`, an integer default for a float column makes `Float64`, and numbers with
text are an error.

`lag` takes the rows in the order they have. On a grouped table it runs once per group, so
every group starts with `default`; [`arrange`](@ref) first when the order matters.

# Examples
```jldoctest
julia> using TableOps

julia> lag([10, 20, 30])
3-element Vector{Union{Missing, Int64}}:
   missing
 10
 20

julia> lag([10, 20, 30], 2; default = 0)
3-element Vector{Int64}:
  0
  0
 10

julia> gt = group_by(Table(; g = ["a", "a", "b"], x = [1, 2, 3]), :g);

julia> pull(mutate(gt; prev = :x => lag), :prev)
3-element Vector{Union{Missing, Int64}}:
  missing
 1
  missing
```
"""
lag(x, k = 1; default = missing) = _shift(:lag, :lead, x, k, default, true)

"""
    lead(x, k = 1; default = missing)

The values of the vector `x` moved `k` rows up: row `i` of the result is `x[i + k]`, and
the last `k` rows are `default`. It is [`lag`](@ref) looking the other way, with the same
rules for `k`, `default` and the result type, and it also starts again in each group.

# Examples
```jldoctest
julia> using TableOps

julia> lead([10, 20, 30])
3-element Vector{Union{Missing, Int64}}:
 20
 30
   missing

julia> lead([10, 20, 30]; default = 0)
3-element Vector{Int64}:
 20
 30
  0
```
"""
lead(x, k = 1; default = missing) = _shift(:lead, :lag, x, k, default, false)

# Places in value order, missing last, and the count.
function _order(verb::Symbol, x)::Tuple{Vector{Int},Int}
    x isa AbstractVector || _argerror(verb, "x must be a vector", x,
        "Pass a column, for example :x => $verb or $verb(t.x).")
    Base.has_offset_axes(x) && _argerror(verb, "x must be indexed from 1",
        Text("axes $(axes(x))"), "Pass collect(x) to get a vector indexed from 1.")
    _hasorder(x) || _argerror(verb, "the values have no order",
        Text("element type $(eltype(x))"),
        "Ranks need values that isless can compare, such as numbers or strings; " *
        "convert the column first.")
    _sortpass(x, collect(1:length(x)), false)::Vector{Int}, count(!ismissing, x)
end

# Run bounds per sorted place, for ties.
function _runs(x::AbstractVector, o::Vector{Int},
               m::Int)::Tuple{Vector{Int},Vector{Int}}
    key = _sortkey(x)
    lo, hi = Vector{Int}(undef, m), Vector{Int}(undef, m)
    s = 1
    while s <= m
        e = s
        while e < m && isequal(key[o[e + 1]], key[o[s]])
            e += 1
        end
        for i in s:e
            lo[i], hi[i] = s, e
        end
        s = e + 1
    end
    lo, hi
end

_rankT(::Type{V}, x::AbstractVector) where {V} =
    Missing <: eltype(x) ? Union{Missing,V} : V

# Missing rows come last in o and get missing.
function _putranks(::Type{R}, o::Vector{Int}, m::Int, vals::Vector)::Vector{R} where {R}
    out = Vector{R}(undef, length(o))
    for s in 1:m
        out[o[s]] = vals[s]
    end
    for s in m + 1:length(o)
        out[o[s]] = missing
    end
    out
end

"""
    row_number(x)

The place of each value of the vector `x` in the sorted order, 1 for the smallest. Equal
values are numbered in the order of their rows, so each number from 1 to the count of
values is used once. `missing` stays `missing` and is not counted. The values need an order
that `isless` gives: `NaN` is the largest, after `Inf`, and `-0.0` equals `0.0`. On a
grouped table the numbering starts again in each group. To number the rows as they are,
write `row_number(1:n())` in a macro, or `t -> row_number(1:nrow(t))`.

# Examples
```jldoctest
julia> using TableOps

julia> row_number([30, 10, 20, 10])
4-element Vector{Int64}:
 4
 1
 3
 2

julia> row_number([3, missing, 1])
3-element Vector{Union{Missing, Int64}}:
 2
  missing
 1
```
"""
function row_number(x)
    o, m = _order(:row_number, x)
    _putranks(_rankT(Int, x), o, m, collect(1:m))
end
row_number() = _argerror(:row_number, "needs a vector", Text("no argument"),
    "Write row_number(x) for the places of the values of x, " *
    "or row_number(1:n()) in a macro to number the rows.")

"""
    min_rank(x)

The rank of each value of the vector `x`, 1 for the smallest. Equal values share the
smallest place of their run, so the ranks `1, 2, 2, 4` leave a gap after a tie (SQL
`RANK`). `missing` stays `missing` and is not counted. The order and the ties are those of
[`row_number`](@ref).

# Examples
```jldoctest
julia> using TableOps

julia> min_rank([30, 10, 20, 10])
4-element Vector{Int64}:
 4
 1
 3
 1
```
"""
function min_rank(x)
    o, m = _order(:min_rank, x)
    lo, _ = _runs(x, o, m)
    _putranks(_rankT(Int, x), o, m, lo)
end

"""
    dense_rank(x)

The rank of each value of the vector `x` without gaps: equal values share a rank and the
next larger value has the next number (SQL `DENSE_RANK`). `missing` stays `missing` and is
not counted. The order and the ties are those of [`row_number`](@ref).

# Examples
```jldoctest
julia> using TableOps

julia> dense_rank([30, 10, 20, 10])
4-element Vector{Int64}:
 3
 1
 2
 1
```
"""
function dense_rank(x)
    o, m = _order(:dense_rank, x)
    lo, _ = _runs(x, o, m)
    d = Vector{Int}(undef, m)
    k = 0
    for s in 1:m
        lo[s] == s && (k += 1)
        d[s] = k
    end
    _putranks(_rankT(Int, x), o, m, d)
end

"""
    percent_rank(x)

The rank of each value of the vector `x` scaled to the range 0 to 1: `(r - 1) / (m - 1)`,
where `r` is its [`min_rank`](@ref) and `m` the number of values that are not `missing`
(SQL `PERCENT_RANK`). A single value has the rank `0.0`. `missing` stays `missing`. The
order and the ties are those of [`row_number`](@ref).

# Examples
```jldoctest
julia> using TableOps

julia> percent_rank([30, 10, 20, 10])
4-element Vector{Float64}:
 1.0
 0.0
 0.6666666666666666
 0.0
```
"""
function percent_rank(x)
    o, m = _order(:percent_rank, x)
    lo, _ = _runs(x, o, m)
    p = Float64[m == 1 ? 0.0 : (l - 1) / (m - 1) for l in lo]
    _putranks(_rankT(Float64, x), o, m, p)
end

"""
    cume_dist(x)

For each value of the vector `x`, the share of the values, not counting `missing`, that are
less than or equal to it: the last place of its run of equal values divided by the count
(SQL `CUME_DIST`). The largest value gets `1.0`. `missing` stays `missing`. The order and
the ties are those of [`row_number`](@ref).

# Examples
```jldoctest
julia> using TableOps

julia> cume_dist([30, 10, 20, 10])
4-element Vector{Float64}:
 1.0
 0.5
 0.75
 0.5
```
"""
function cume_dist(x)
    o, m = _order(:cume_dist, x)
    _, hi = _runs(x, o, m)
    _putranks(_rankT(Float64, x), o, m, Float64[h / m for h in hi])
end

"""
    ntile(x, k)

Cut the vector `x` into `k` groups, numbered from 1 for the smallest values (SQL
`NTILE`). The group sizes differ by at most one, the larger groups first: `m` values that
are not `missing` give `m ÷ k` values to each group and one more to each of the first
`m % k` groups. With fewer than `k` values every value is a group of its own. Equal values
are placed in the order of their rows, as [`row_number`](@ref) does, so a tie can fall in
two groups. `k` must be a positive integer. `missing` stays `missing`.

# Examples
```jldoctest
julia> using TableOps

julia> ntile(1:7, 4)
7-element Vector{Int64}:
 1
 1
 2
 2
 3
 3
 4
```
"""
function ntile(x, k)
    (k isa Integer && !(k isa Bool) && k > 0) || _argerror(:ntile,
        "k must be a positive integer", k, "Write ntile(x, 4) for quartiles.")
    o, m = _order(:ntile, x)
    kk = Int(min(k, max(m, 1)))
    q, r = divrem(m, kk)
    big = r * (q + 1)
    g = Int[s <= big ? (s - 1) ÷ (q + 1) + 1 : r + (s - big - 1) ÷ q + 1 for s in 1:m]
    _putranks(_rankT(Int, x), o, m, g)
end

# Bounds are one value or one value per row.
function _bound(verb::Symbol, name::Symbol, b, n::Int)
    if !(b isa AbstractVector)
        _notvalue(b) && _argerror(verb, "$name must be a value or a vector", b,
            "Write between(x, 1, 5).")
        return b
    end
    length(b) == n || _argerror(verb, "$name has the wrong length",
        Text("$name has $(length(b)) values, x has $n"),
        "Give one value, or one value per row.")
    b
end

_at(b::AbstractVector, i::Int) = b[firstindex(b) + i - 1]
_at(b, i::Int) = b

_etype(b::AbstractVector) = eltype(b)
_etype(b) = typeof(b)

function _betweenT(x, lo, hi)
    any(a -> Missing <: _etype(a), (x, lo, hi)) ? Union{Missing,Bool} : Bool
end

function _between(::Type{R}, x::AbstractVector, lo, hi)::Vector{R} where {R}
    n = length(x)
    f = firstindex(x)
    out = Vector{R}(undef, n)
    for i in 1:n
        v = x[f + i - 1]
        out[i] = (v >= _at(lo, i)) & (v <= _at(hi, i))
    end
    out
end

"""
    between(x, lo, hi)

`true` where `lo <= x <= hi`, both ends included, for a vector `x` and bounds that are one
value or one value per row. It is `(x >= lo) & (x <= hi)` with three-valued logic, so a
`missing` that cannot change the answer does not make it `missing`; for example
`between([10], missing, 8)` is `[false]`. With `lo > hi` no value is between, and `NaN` is
never between. The bounds must be comparable with `x`: numbers with numbers, text with
text.

# Examples
```jldoctest
julia> using TableOps

julia> between([1, 5, 10], 2, 10)
3-element Vector{Bool}:
 0
 1
 1

julia> between([1, 5, 10], 2, missing)
3-element Vector{Union{Missing, Bool}}:
 0
  missing
  missing
```
"""
function between(x, lo, hi)
    x isa AbstractVector || _argerror(:between, "x must be a vector", x,
        "Pass a column, for example between(t.x, 1, 5).")
    n = length(x)
    lo, hi = _bound(:between, :lo, lo, n), _bound(:between, :hi, hi, n)
    for (name, b) in ((:lo, lo), (:hi, hi))
        S, B = nonmissingtype(eltype(x)), nonmissingtype(_etype(b))
        (S === Union{} || B === Union{} || hasmethod(isless, Tuple{S,B})) ||
            _argerror(:between, "x and $name cannot be compared",
                Text("$(eltype(x)) and $(_etype(b))"),
                "Compare numbers with numbers, or text with text.")
    end
    _between(_betweenT(x, lo, hi), x, lo, hi)
end

# A value of case_when: one value, or one value per row.
function _caseval(what::String, v, n::Int)
    if v isa AbstractVector
        length(v) == n || _argerror(:case_when, "a value vector has the wrong length",
            Text("$what has $(length(v)) values, the conditions have $n"),
            "Give one value, or one value per row.")
    else
        (v === nothing || _notvalue(v) || _istable(v)) && _argerror(:case_when,
            "a value must be a single value or a vector", v,
            "Write condition => 1, condition => x, or condition => missing.")
    end
    v
end

function _casecond(i::Int, c, n::Int)
    what = c isa AbstractVector ? "a vector of $(eltype(c))" : _fmt_value(c)
    c isa AbstractVector{<:Union{Missing,Bool}} || _argerror(:case_when,
        "a condition must be a vector of true, false or missing",
        Text("condition $i is $what"),
        "Write a comparison on a column, such as x > 1 in a macro; " *
        "for the rest of the rows use default =.")
    length(c) == n || _argerror(:case_when, "conditions have different lengths",
        Text("condition $i has $(length(c)) values, condition 1 has $n"),
        "Build every condition from the same columns.")
    c
end

# An abstract element type is read from the values present.
function _etypes(v::AbstractVector)
    T = eltype(v)
    T === Missing || isconcretetype(nonmissingtype(T)) ? Type[T] :
        unique!(Type[typeof(x) for x in v])
end
_etypes(v) = Type[typeof(v)]

# One type for all values and the default.
function _casetype(vals::Tuple, default)
    ts = Type[T for v in (vals..., default) for T in _etypes(v)]
    miss = any(T -> Missing <: T, ts)
    seen = unique!(Type[nonmissingtype(T) for T in ts])
    filter!(T -> T !== Union{}, seen)
    S = isempty(seen) ? Union{} : _mergetypes(seen)
    S isa Tuple && _argerror(:case_when, "the values do not combine",
        Text("$(seen[S[1]]) and $(seen[S[2]])"),
        "Numbers combine with numbers and text with text; any other mix is an error. " *
        "Give every value one type.")
    S === Union{} ? Missing : miss ? Union{Missing,S} : S
end

_asvec(v::AbstractVector) = v
_asvec(v) = (v,)

function _checkcaseexact(::Type{R}, vals::Tuple, default) where {R}
    F = nonmissingtype(R)
    F <: AbstractFloat || return
    for v in (vals..., default)
        _maybeint(_etype(v)) && _checkexact(:case_when, :value, F, _asvec(v), nothing)
    end
end

# Function barrier: concrete types in here.
function _casefill(::Type{R}, conds::Tuple, vals::Tuple, default,
                   n::Int)::Vector{R} where {R}
    out = Vector{R}(undef, n)
    done = falses(n)
    for (c, v) in zip(conds, vals)
        _casebranch!(out, done, c, v)
    end
    for i in 1:n
        done[i] || (out[i] = _at(default, i))
    end
    out
end

function _casebranch!(out::Vector, done::BitVector, c::AbstractVector, v)
    for i in eachindex(out)
        if !done[i] && c[firstindex(c) + i - 1] === true
            out[i] = _at(v, i)
            done[i] = true
        end
    end
end

"""
    case_when(condition => value, ...; default = missing)

A column that takes, in each row, the value of the first condition that is `true` there
(SQL `CASE WHEN`). A condition is a vector of `true`, `false` or `missing`, and a
`missing` condition is not met. A value is one value, repeated, or a vector with one value
per row. A row that no condition meets gets `default`, one value or one value per row,
which is `missing` unless you give another. At least one pair is needed and the conditions
must have one length. A single `true` is not a condition: use `default =` for the other
rows.

The result has one element type. The values and the default combine as under
[`mutate`](@ref): the same type, or numbers (integers to the wider integer, integers with
floats to a float of at least `Float64`); text with numbers, and `Bool` with numbers, are an
error. The result can hold `missing` when `default` is `missing` or a value can be, as the
types say, not as the rows are.

# Examples
```jldoctest
julia> using TableOps

julia> x = [1, 5, 10];

julia> case_when(x .< 3 => "low", x .< 8 => "mid"; default = "high")
3-element Vector{String}:
 "low"
 "mid"
 "high"

julia> case_when(x .< 3 => 1, x .< 8 => 2.5)
3-element Vector{Union{Missing, Float64}}:
 1.0
 2.5
  missing
```
"""
function case_when(pairs::Pair...; default = missing)
    isempty(pairs) && _argerror(:case_when, "needs at least one condition => value",
        Text("no pairs"), "Write case_when(x .> 1 => \"big\"; default = \"small\").")
    n = pairs[1].first isa AbstractVector ? length(pairs[1].first) : 0
    conds = Tuple(_casecond(i, p.first, n) for (i, p) in enumerate(pairs))
    vals = Tuple(_caseval("value $i", p.second, n) for (i, p) in enumerate(pairs))
    _caseval("default", default, n)
    R = _casetype(vals, default)
    _checkcaseexact(R, vals, default)
    _casefill(R, conds, vals, default, n)
end
case_when(args...; kw...) = _argerror(:case_when, "needs condition => value pairs",
    Text(join(map(a -> repr(a; context = :limit => true), args), ", ")),
    "Write case_when(x .> 1 => \"big\"; default = \"small\").")

"""
    window_function(f)

`true` if `f` is a window helper: a function of a whole column whose value in a row depends
on the order of the rows of its group or series, on the row before or after it, so that it
must not run over a group that mixes several series. These are [`lag`](@ref),
[`lead`](@ref), [`rolling_sum`](@ref), [`rolling_mean`](@ref), [`rolling_min`](@ref),
[`rolling_max`](@ref), [`rolling_var`](@ref), [`rolling_std`](@ref) and
[`rolling`](@ref); every other function gives `false`. The ranks ([`min_rank`](@ref),
[`ntile`](@ref) and the others) depend on the values of the group, not on the order of
its rows (a tie goes by row order, which a panel fixes), so they give `false`. A
[`PanelTable`](@ref) reads this trait to refuse a window helper over groups that mix series.
To mark your own helper, add a method:

```julia
myhelper(x) = ...
TableOps.window_function(::typeof(myhelper)) = true
```

Nothing else is needed for it to run per group: every specification already runs once per
group of a grouped table. A function written as a lambda cannot be told apart and gives
`false`. A helper composed with `∘` or fixed with `Base.Fix1` or `Base.Fix2` counts.

# Examples
```jldoctest
julia> using TableOps

julia> window_function(lag), window_function(sum)
(true, false)
```
"""
window_function(f) = false
window_function(::typeof(lag)) = true
window_function(::typeof(lead)) = true
window_function(c::ComposedFunction) = window_function(c.outer) || window_function(c.inner)
window_function(f::Union{Base.Fix1,Base.Fix2}) = window_function(f.f)

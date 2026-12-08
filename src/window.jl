# Rolling windows: trailing windows over a whole column.

# k is a positive integer; a large k is fine.
function _windowk(verb::Symbol, k, hint::String)::Int
    (k isa Integer && !(k isa Bool)) || _argerror(verb, "k must be an integer", k, hint)
    k < 1 && _argerror(verb, "k must be at least 1", k,
        "A window holds the k rows that end at the current row; k = 1 is the row alone.")
    Int(min(k, typemax(Int)))
end

function _wprep(verb::Symbol, x, k, partial, hint::String)::Int
    x isa AbstractVector || _argerror(verb, "x must be a vector", x,
        "Pass a column, for example " *
        (verb === :rolling ? "rolling(f, t.x, 3)." : "$verb(t.x, 3)."))
    Base.has_offset_axes(x) && _argerror(verb, "x must be indexed from 1",
        Text("axes $(axes(x))"), "Pass collect(x) to get a vector indexed from 1.")
    partial isa Bool || _argerror(verb, "partial must be true or false", partial,
        "Write partial = true to also get the first k - 1 rows from shorter windows.")
    _windowk(verb, k, hint)
end

const _WNUM = Union{Bool,Int8,Int16,Int32,Int64,UInt8,UInt16,UInt32,UInt64,
                    Float16,Float32,Float64}

# The element type without missing, or an error.
function _wnumber(verb::Symbol, x)::Type
    S = nonmissingtype(eltype(x))
    (S === Union{} || (isconcretetype(S) && S <: _WNUM)) && return S
    _argerror(verb, "x must hold numbers of one fixed-size type",
        Text("element type $(eltype(x))"),
        "Convert the column first, or use rolling(f, x, k) with a function of your " *
        "own, which takes any type.")
end

# The types decide, not the values.
_wtype(::Type{R}, ::Type{T}, partial::Bool) where {R,T} =
    (Missing <: T || !partial) ? Union{Missing,R} : R

_allmissing(x::AbstractVector)::Vector{Missing} = fill(missing, length(x))

# Drop the row that leaves, add the one that enters.
function _slide(st, x::AbstractVector, k::Int, partial::Bool, emit::E,
                ::Type{R})::Vector{R} where {E,R}
    n = length(x)
    out = Vector{R}(undef, n)
    nmiss = 0
    for i in 1:n
        if i > k
            u = x[i - k]
            u === missing ? (nmiss -= 1) : _drop!(st, u, i - k)
        end
        v = x[i]
        v === missing ? (nmiss += 1) : _add!(st, v, i)
        out[i] = (nmiss > 0 || (i < k && !partial)) ? missing :
                 emit(st, x, max(i - k + 1, 1), i)
    end
    out
end

# Integers: an exact running sum.
mutable struct _SumI
    s::Int128
end
_add!(st::_SumI, v, i::Int) = (st.s += Int128(v); nothing)
_drop!(st::_SumI, v, i::Int) = (st.s -= Int128(v); nothing)

# Floats: a compensated sum plus counts of Inf and NaN.
mutable struct _SumF
    s::Float64
    c::Float64
    cc::Float64
    nan::Int
    pinf::Int
    ninf::Int
    since::Int
    k::Int
    err::Float64
    nref::Int
end
_SumF(k::Int) = _SumF(0.0, 0.0, 0.0, 0, 0, 0, 0, k, 0.0, 0)

function _neumaier!(st::_SumF, v::Float64)
    t = st.s + v
    e = abs(st.s) >= abs(v) ? (st.s - t) + v : (v - t) + st.s
    c2 = st.c + e
    b = c2 - st.c
    st.cc += (st.c - (c2 - b)) + (e - b)
    st.err += _U * abs(st.cc)
    st.c = c2
    st.s = t
    nothing
end

function _add!(st::_SumF, v, i::Int)
    f = Float64(v)
    st.since += 1
    isfinite(f) ? _neumaier!(st, f) :
        isnan(f) ? (st.nan += 1) : f > 0 ? (st.pinf += 1) : (st.ninf += 1)
    nothing
end

function _drop!(st::_SumF, v, i::Int)
    f = Float64(v)
    isfinite(f) ? _neumaier!(st, -f) :
        isnan(f) ? (st.nan -= 1) : f > 0 ? (st.pinf -= 1) : (st.ninf -= 1)
    nothing
end

_sumfinite(st::_SumF) = isfinite(st.s) && isfinite(st.c) && isfinite(st.cc)

# A fresh sum of the window ends any drift.
function _refresh!(st::_SumF, x, lo::Int, hi::Int)
    st.s = 0.0
    st.c = 0.0
    st.cc = 0.0
    st.err = 0.0
    for j in lo:hi
        f = Float64(x[j])
        isfinite(f) && _neumaier!(st, f)
    end
    if !_sumfinite(st)
        # Scaled down, only the exact sum can overflow.
        sh = 2 + 8 * sizeof(Int) - leading_zeros(hi - lo + 1)
        down, up = ldexp(1.0, -sh), ldexp(1.0, sh)
        st.s = 0.0
        st.c = 0.0
        st.cc = 0.0
        st.err = 0.0
        for j in lo:hi
            f = Float64(x[j])
            isfinite(f) && _neumaier!(st, f * down)
        end
        st.s *= up
        st.c *= up
        st.cc *= up
        st.err *= up
    end
    st.since = 0
    st.nref += 1
    nothing
end

# The three terms added exactly (TwoSum), then rounded once.
function _value(st::_SumF)::Float64
    h = st.s + st.c
    isfinite(h) || return h
    b = h - st.s
    h + (((st.s - (h - b)) + (st.c - b)) + st.cc)
end

# Refresh when the rounding left in cc matters.
function _total(st::_SumF, x, lo::Int, hi::Int)::Float64
    # ponytail: cancelling mixed-scale windows refresh every row
    (st.since >= st.k || !_sumfinite(st) || st.err > _U * abs(_value(st))) &&
        _refresh!(st, x, lo, hi)
    st.nan > 0 && return NaN
    st.pinf > 0 && return st.ninf > 0 ? NaN : Inf
    st.ninf > 0 && return -Inf
    _value(st)
end

struct _ESum{R} end
struct _EMean{R} end

_sumoverflow(verb::Symbol, i::Int, s, ::Type{R}) where {R} = _argerror(verb,
    "a window sum does not fit in $R", Text("the window ending at row $i sums to $s"),
    "Convert the column first, for example rolling_sum(Float64.(x), k).")

function (::_ESum{R})(st::_SumI, x, lo::Int, i::Int) where {R}
    s = st.s
    (typemin(R) <= s <= typemax(R)) || _sumoverflow(:rolling_sum, i, s, R)
    R(s)
end
(::_EMean{R})(st::_SumI, x, lo::Int, i::Int) where {R} = R(Float64(st.s) / (i - lo + 1))
(::_ESum{R})(st::_SumF, x, lo::Int, i::Int) where {R} = R(_total(st, x, lo, i))
(::_EMean{R})(st::_SumF, x, lo::Int, i::Int) where {R} =
    R(_total(st, x, lo, i) / (i - lo + 1))

_winit(::Type{S}, k::Int) where {S<:AbstractFloat} = _SumF(k)
_winit(::Type{S}, k::Int) where {S} = _SumI(0)

function _rollsum(verb::Symbol, x, k, partial, mean::Bool)
    kk = _wprep(verb, x, k, partial, "Write $verb(x, 3) for a window of three rows.")
    S = _wnumber(verb, x)
    S === Union{} && return _allmissing(x)
    base = mean ? float(S) : typeof(sum(S[]))
    R = _wtype(base, eltype(x), partial)
    emit = mean ? _EMean{base}() : _ESum{base}()
    _slide(_winit(S, kk), x, kk, partial, emit, R)
end

"""
    rolling_sum(x, k; partial = false)

The sum of each trailing window of `k` rows of the vector `x`: row `i` of the result is
the sum of rows `i - k + 1` to `i`. The first `k - 1` rows are `missing`, because their
window is not full; `partial = true` sums the rows there are instead. A window that holds
a `missing` gives `missing`, a `NaN` gives `NaN` and `Inf` with `-Inf` gives `NaN`, as
`sum` does: nothing is skipped. To skip missing values, use [`rolling`](@ref) with a
function that does. A `k` above `length(x)` is allowed: no window is full, so the result is
`missing` unless `partial = true`. `k` must be an integer of at least 1.

`x` holds `Bool`, fixed-size integers (up to 64 bits) or floats. As `sum`, integers and
`Bool` sum to `Int` (`UInt` for unsigned types) and floats to their own type. An integer
window sum that does not fit is an error, never a wrapped value. Float sums are
accurate to rounding of each window's own sum, however large a value that left the window
was, and a non-finite value that has left no longer matters. A sum of zero is `0.0`, never
`-0.0` (`sum([-0.0, -0.0])` is `-0.0`; the two are `==`). A sum that overflows only in
the middle is finite; `Inf` or `-Inf` appears when the exact sum is within about one unit
in the last place of `floatmax` or beyond, as IEEE 754 overflow does at that threshold. The
cost is O(`length(x)`); a window whose sum cancels to (nearly) zero while mixing very
different scales (amounts of `1e8` and `1e-4` that are later reversed) may cost O(`k`)
each, so the worst case is O(`length(x)` `k`). Prices, seasonal factors, differenced series
and sparse ledgers stay O(`length(x)`).

The result has the type `Union{Missing,T}`, unless `partial = true` and `x` cannot hold
`missing`. It is the column in a grouped table or panel too: the function runs once per
group or series, so a window never crosses one. Rows are taken in the order they have, so
[`arrange`](@ref) first when it matters (a panel is always in time order). On a series with
gaps a window of `k` rows is not `k` periods: see [`fill_gaps`](@ref).

# Examples
```jldoctest
julia> using TableOps

julia> rolling_sum([1, 2, 3, 4, 5], 3)
5-element Vector{Union{Missing, Int64}}:
   missing
   missing
  6
  9
 12

julia> rolling_sum([1.5, 2.5, 3.5], 2; partial = true)
3-element Vector{Float64}:
 1.5
 4.0
 6.0
```
"""
rolling_sum(x, k; partial = false) = _rollsum(:rolling_sum, x, k, partial, false)

"""
    rolling_mean(x, k; partial = false)

The mean of each trailing window of `k` rows of the vector `x`: [`rolling_sum`](@ref)
divided by the number of rows in the window (`k`, or fewer with `partial = true`). The
rules for `k`, `partial`, `missing`, `NaN`, the element types of `x`, grouped tables and
panels are those of [`rolling_sum`](@ref). The result is a `Float64` for integers and
`Bool`, and the float type of `x` otherwise, with `missing` as for `rolling_sum`.

The mean is within `4 eps` of the sum of the absolute values of the window divided by its
row count when the window's sum is finite (a result in a subnormal or `Float16` range is
limited by the precision of its type). A window whose sum overflows gives `Inf`, as
`Statistics.mean([M, M, M])` with `M = floatmax()` does, even when the mean would fit.

# Examples
```jldoctest
julia> using TableOps

julia> rolling_mean([1, 2, 3, 4], 2)
4-element Vector{Union{Missing, Float64}}:
  missing
 1.5
 2.5
 3.5

julia> rolling_mean([1.0, 2.0, 6.0], 2; partial = true)
3-element Vector{Float64}:
 1.0
 1.5
 4.0
```
"""
rolling_mean(x, k; partial = false) = _rollsum(:rolling_mean, x, k, partial, true)
window_function(::typeof(rolling_sum)) = true
window_function(::typeof(rolling_mean)) = true

# Minimum and maximum: a ring buffer of candidates.
mutable struct _Queue{T,O}
    idx::Vector{Int}
    val::Vector{T}
    head::Int
    len::Int
    nan::Int
end

_Queue{T,O}(cap::Int) where {T,O} =
    _Queue{T,O}(Vector{Int}(undef, cap), Vector{T}(undef, cap), 1, 0, 0)

_isnan(v) = v isa AbstractFloat && isnan(v)

# A later row as good as b lasts longer than b.
_dom(::Type{_Queue{T,:max}}, v, b) where {T} = !isless(v, b)
_dom(::Type{_Queue{T,:min}}, v, b) where {T} = !isless(b, v)

function _slot(st::_Queue, j::Int)::Int
    p = st.head + j - 1
    p > length(st.idx) ? p - length(st.idx) : p
end

function _add!(st::_Queue{T,O}, v, i::Int) where {T,O}
    if _isnan(v)
        st.nan += 1
        return nothing
    end
    while st.len > 0 && _dom(typeof(st), v, st.val[_slot(st, st.len)])
        st.len -= 1
    end
    p = _slot(st, st.len + 1)
    st.idx[p] = i
    st.val[p] = v
    st.len += 1
    nothing
end

function _drop!(st::_Queue, v, j::Int)
    if _isnan(v)
        st.nan -= 1
    elseif st.len > 0 && st.idx[st.head] == j
        st.head = _slot(st, 2)
        st.len -= 1
    end
    nothing
end

struct _EExt end

_nan(::Type{R}) where {R<:AbstractFloat} = R(NaN)
_nan(::Type{R}) where {R} = error("unreachable: only floats hold NaN")

(::_EExt)(st::_Queue{T}, x, lo::Int, i::Int) where {T} =
    st.nan > 0 ? _nan(T) : st.val[st.head]

function _rollext(verb::Symbol, op::Symbol, x, k, partial)
    kk = _wprep(verb, x, k, partial, "Write $verb(x, 3) for a window of three rows.")
    S = nonmissingtype(eltype(x))
    S === Union{} && return _allmissing(x)
    _hasorder(x) || _argerror(verb, "the values have no order",
        Text("element type $(eltype(x))"),
        "Use rolling(f, x, k) with a function of your own, or convert the column to " *
        "numbers, strings or dates.")
    st = _Queue{S,op}(min(kk, length(x)) + 1)
    _slide(st, x, kk, partial, _EExt(), _wtype(S, eltype(x), partial))
end

"""
    rolling_min(x, k; partial = false)

The smallest value in each trailing window of `k` rows of the vector `x`; the rules for
`k`, `partial`, `missing`, grouped tables and panels are those of
[`rolling_sum`](@ref). A window with a `NaN` gives `NaN`, as `minimum` does, and `-0.0` is
smaller than `0.0`. `x` can hold any values that `isless` compares (numbers, strings,
dates). The result has the element type of `x`, with `missing` as for `rolling_sum`. The
cost is O(`length(x)`), with no work per window, whatever `k` is.

# Examples
```jldoctest
julia> using TableOps

julia> rolling_min([3, 1, 4, 1, 5], 2)
5-element Vector{Union{Missing, Int64}}:
  missing
 1
 1
 1
 1

julia> rolling_min(["b", "a", "c"], 2; partial = true)
3-element Vector{String}:
 "b"
 "a"
 "a"
```
"""
rolling_min(x, k; partial = false) = _rollext(:rolling_min, :min, x, k, partial)

"""
    rolling_max(x, k; partial = false)

The largest value in each trailing window of `k` rows of the vector `x`: the rules are
those of [`rolling_min`](@ref), with the largest value in place of the smallest (a `NaN`
gives `NaN`, and `0.0` is larger than `-0.0`).

# Examples
```jldoctest
julia> using TableOps

julia> rolling_max([3, 1, 4, 1, 5], 3)
5-element Vector{Union{Missing, Int64}}:
  missing
  missing
 4
 4
 5
```
"""
rolling_max(x, k; partial = false) = _rollext(:rolling_max, :max, x, k, partial)
window_function(::typeof(rolling_min)) = true
window_function(::typeof(rolling_max)) = true

# Variance: Welford's update on shifted values, both ways.
mutable struct _VarS
    cnt::Int
    nbad::Int
    c::Float64
    m::Float64
    m2::Float64
    err::Float64
end
_VarS() = _VarS(0, 0, 0.0, 0.0, 0.0, 0.0)

const _U = eps(Float64) / 2
const _VARTOL = 1e-11

function _add!(st::_VarS, v, i::Int)
    f = Float64(v)
    if !isfinite(f)
        st.nbad += 1
        return nothing
    end
    st.cnt == 0 && (st.c = f)
    y = f - st.c
    st.cnt += 1
    d = y - st.m
    st.m += d / st.cnt
    e = d * (y - st.m)
    st.err += 64 * _U * (st.m2 + abs(e) + abs(d * st.m))
    st.m2 += e
    nothing
end

function _drop!(st::_VarS, v, i::Int)
    f = Float64(v)
    if !isfinite(f)
        st.nbad -= 1
        return nothing
    end
    if st.cnt == 1
        st.cnt = 0
        st.m = 0.0
        st.m2 = 0.0
        st.err = 0.0
        return nothing
    end
    y = f - st.c
    st.cnt -= 1
    d = y - st.m
    st.m -= d / st.cnt
    e = d * (y - st.m)
    st.err += 64 * _U * (st.m2 + abs(e) + abs(d * st.m))
    st.m2 -= e
    nothing
end

# Corrected two-pass (Chan, Golub and LeVeque 1983).
function _refresh!(st::_VarS, x, lo::Int, hi::Int)
    len = hi - lo + 1
    mu = 0.0
    for j in lo:hi
        mu += Float64(x[j]) / len
    end
    sm = 0.0
    for j in lo:hi
        sm += Float64(x[j]) - mu
    end
    m = sm / len
    m2 = 0.0
    for j in lo:hi
        d = (Float64(x[j]) - mu) - m
        m2 += d * d
    end
    st.c = mu
    st.cnt = len
    if isfinite(m2)
        st.m = m
        st.m2 = m2
        st.err = 2 * len * _U * m2
    else
        st.m = 0.0
        st.m2 = Inf
        st.err = Inf
    end
    nothing
end

struct _EVar{R,S} end

function (::_EVar{R,S})(st::_VarS, x, lo::Int, i::Int) where {R,S}
    (st.nbad > 0 || st.cnt < 2) && return R(NaN)
    ok = isfinite(st.m2) && isfinite(st.err) && st.m2 >= 0 && st.err <= _VARTOL * st.m2
    ok || _refresh!(st, x, lo, i)
    v = max(st.m2, 0.0) / (st.cnt - 1)
    R(S ? sqrt(v) : v)
end

function _rollvar(verb::Symbol, x, k, partial, sd::Bool)
    kk = _wprep(verb, x, k, partial, "Write $verb(x, 3) for a window of three rows.")
    S = _wnumber(verb, x)
    S === Union{} && return _allmissing(x)
    R = float(S)
    _slide(_VarS(), x, kk, partial, _EVar{R,sd}(), _wtype(R, eltype(x), partial))
end

"""
    rolling_var(x, k; partial = false)

The sample variance (divisor `n - 1`, as `Statistics.var`) of each trailing window of `k`
rows of the vector `x`. The rules for `k`, `partial`, `missing`, the element types of `x`,
grouped tables and panels are those of [`rolling_sum`](@ref). A window with a `NaN`, `Inf`
or `-Inf` gives `NaN`, and so does a window of one row (`k = 1`, or the first row with
`partial = true`), whose variance is not defined: `var([5.0])` is `NaN` too. The result is
a `Float64` for integers and `Bool`, and the float type of `x` otherwise, with `missing` as
for `rolling_sum`, and is never negative.

The update adds and removes one row at a time, on values shifted by a recent mean, and
keeps a bound on its own rounding error; where the bound passes 1e-11 of the variance (a
large value that has just left, a window of equal values, a mean that moves fast) it
recomputes that window with the corrected two-pass formula. The result is within about
1e-11 of the variance, relative, also for values like `1e9 .+ 1e-3 .* randn(n)`, where the
textbook formula and a plain running update lose every digit; it is not the plain
`Statistics.var` of the window in those cases, which is the less accurate. The cost is
O(`length(x)`), apart from the recomputed windows.

# Examples
```jldoctest
julia> using TableOps

julia> rolling_var([1.0, 2.0, 4.0, 8.0], 2)
4-element Vector{Union{Missing, Float64}}:
  missing
 0.5
 2.0
 8.0

julia> rolling_var([1, 3, 5], 2; partial = true)
3-element Vector{Float64}:
 NaN
   2.0
   2.0
```
"""
rolling_var(x, k; partial = false) = _rollvar(:rolling_var, x, k, partial, false)

"""
    rolling_std(x, k; partial = false)

The square root of [`rolling_var`](@ref): the sample standard deviation of each trailing
window, with the same rules for `k`, `partial`, `missing`, `NaN`, element types, and
result type.

# Examples
```jldoctest
julia> using TableOps

julia> rolling_std([1.0, 3.0, 3.0, 7.0], 2)
4-element Vector{Union{Missing, Float64}}:
  missing
 1.4142135623730951
 0.0
 2.8284271247461903
```
"""
rolling_std(x, k; partial = false) = _rollvar(:rolling_std, x, k, partial, true)
window_function(::typeof(rolling_var)) = true
window_function(::typeof(rolling_std)) = true

_onevalue(i::Int, r) = r isa AbstractVector || _istable(r) || _notvalue(r) ?
    _argerror(:rolling, "f must give a single value per window",
        Text("f gave " * (r isa AbstractVector ? "a vector of $(_values(length(r)))" :
             _istable(r) ? "a table" : "a value of type $(_fmt_value(typeof(r)))") *
             " for the window ending at row $i"),
        "Reduce the window to one value, for example with sum or last.") :
    r === nothing ? _argerror(:rolling, "f returned nothing",
        Text("the window ending at row $i"),
        "Return a value; use missing for an absent one.") : r

"""
    rolling(f, x, k; partial = false)

Apply the function `f` to each trailing window of `k` rows of the vector `x` and collect
the results: row `i` is `f` of rows `i - k + 1` to `i`, `missing` in the first `k - 1` rows
unless `partial = true`, when `f` gets the shorter windows. Use it for any function the
`rolling_*` helpers do not cover, such as `median` or a quantile; it costs O(`k`) per row
and as much as `f` itself. `f` gets each window as a plain vector, with its `missing`
values in it, so it decides what to do with them (`sum(skipmissing(w))` skips, `sum(w)`
propagates). The window is a copy, refilled for every row, so `f` cannot change `x`; do
not keep it. `f` must return one value for each window: a vector, a table or `nothing` is
an error, and a function whose name ends in `!` is refused.

The results combine as in [`mutate`](@ref): one element type (integers with floats make
floats, any other mix is an error), `missing` where a window was not full or `f` returned
it. The grouped and panel rules are those of [`rolling_sum`](@ref).

# Examples
```jldoctest
julia> using TableOps

julia> rolling(w -> maximum(w) - minimum(w), [3, 1, 4, 1, 5], 3)
5-element Vector{Union{Missing, Int64}}:
  missing
  missing
 3
 3
 4

julia> rolling(sum, [1.0, 2.0, 3.0], 2; partial = true)
3-element Vector{Float64}:
 1.0
 3.0
 5.0
```
"""
function rolling(f, x, k; partial = false)
    f isa Function || _argerror(:rolling, "f must be a function", f,
        "Write rolling(mean, x, 3), with mean from Statistics.")
    _nobang(:rolling, f)
    kk = _wprep(:rolling, x, k, partial,
        "Write rolling(f, x, 3) for a window of three rows.")
    n = length(x)
    res = Vector{Any}(undef, n)
    buf = Vector{eltype(x)}(undef, 0)
    sizehint!(buf, min(kk, n))
    for i in 1:n
        if i < kk && !partial
            res[i] = missing
            continue
        end
        lo = max(i - kk + 1, 1)
        resize!(buf, i - lo + 1)
        copyto!(buf, 1, x, lo, i - lo + 1)
        res[i] = _onevalue(i, f(buf))
    end
    _concrete(:rolling, :result, res)
end

window_function(::typeof(rolling)) = true

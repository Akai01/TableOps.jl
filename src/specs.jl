# One column spec: f of the input columns, or of the table.
struct ColSpec{F,C<:Tuple}
    name::Symbol
    inputs::Vector{Symbol}
    f::F
    calls::C
end

# A zero-column spec: a function of the number of rows.
struct _RowsFn{F} <: Function
    f::F
end
(r::_RowsFn)(n::Int) = r.f(n)

# The functions a spec calls; a macro spec has them.
_calls(f) = ()
_calls(r::_RowsFn) = _calls(r.f)

struct Each{F}
    f::F
end

Base.show(io::IO, e::Each) = print(io, "each(", e.f, ")")

(e::Each)(cols::AbstractVector...) = map(e.f, cols...)

struct Across{C,F}
    cols::C
    fns::F
    names::String
end

Base.show(io::IO, a::Across) = print(io, "across(", repr(a.cols), ", ", repr(a.fns),
    "; names = ", repr(a.names), ")")

"""
    each(f)

Apply `f` element by element in a column specification, as in
`:a => each(f)`. With several columns, `[:a, :b] => each(f)` calls `f` on
the values of one row at a time.

# Examples
```jldoctest
julia> using TableOps

julia> each(x -> x * 2)([1, 2])
2-element Vector{Int64}:
 2
 4
```
"""
each(f::Function) = Each(f)
each(x) = _argerror(:each, "needs a function", x,
    "Write each(f), for example :a => each(round).")

_ispositional(x) = x isa Union{Symbol,Pair,Each,Across}

const _SPEC_SHAPES = "Use :col, :col => f, [:a, :b] => f, :col => each(f), " *
    "name = :col, name = value or name = t -> …."
const _CONDITION_SHAPES = "Use :flag (a Bool column), :col => f, [:a, :b] => f, " *
    ":col => each(f) or a function of the table such as t -> t.x .> 1."

function _specs(verb::Symbol, args::Tuple, kwargs; allow_unnamed::Bool = false)
    out = ColSpec[]
    for x in args
        x isa Across && (push!(out, _acrossspec(verb, x)); continue)
        (_ispositional(x) || (allow_unnamed && x isa Function)) || _argerror(verb,
            allow_unnamed ? "not a valid condition" : "not a valid column specification",
            x, allow_unnamed ? _CONDITION_SHAPES : _SPEC_SHAPES)
        s = _spec(verb, Symbol(""), x)
        allow_unnamed || _argerror(verb, "a column specification needs a name", x,
            "Write name = $(_fmt_value(x)).")
        push!(out, s)
    end
    for (name, x) in pairs(kwargs)
        name === Symbol("") && _argerror(verb, "a column name cannot be empty", name,
            "Give the column a name.")
        push!(out, _spec(verb, name, x))
    end
    out
end

_spec(verb::Symbol, name::Symbol, x::Symbol) = ColSpec(name, [x], identity, ())
function _spec(verb::Symbol, name::Symbol, x::Function)
    _nobang(verb, x)
    ColSpec(name, Symbol[], x, _calls(x))
end
_spec(verb::Symbol, name::Symbol, x::Across) = _argerror(verb,
    "across makes its own names", Text("$name = across(…)"),
    "Write across(cols, fns) without a name; names = \"{col}_{fn}\" sets the names.")
_spec(verb::Symbol, name::Symbol, x::Each) = _argerror(verb,
    "each(f) needs a column to work on", Text("each(f)"), "Write :col => each(f).")

function _spec(verb::Symbol, name::Symbol, x::Pair)
    inputs = _inputs(verb, x.first)
    _nobang(verb, x.second)
    x.second isa Union{Function,Each} || _argerror(verb,
        "the right side of => must be a function or each(f)", x.second,
        "Write :a => f, where f takes whole columns, " *
        "or :a => each(f) to apply f to each element.")
    ColSpec(name, inputs, x.second, _calls(x.second))
end

function _spec(verb::Symbol, name::Symbol, x)
    verb === :summarize ? _single(name, x, nothing) : _checkvalue(verb, name, x)
    ColSpec(name, Symbol[], Returns(x), ())
end

# These are usually a forgotten collect.
_notvalue(x) = !(x isa AbstractVector) &&
    (x isa Union{Tuple,NamedTuple,Base.Generator,AbstractSet,AbstractDict,AbstractArray,
                 Base.SkipMissing,Base.ValueIterator} ||
     parentmodule(typeof(x)) === Base.Iterators)

function _checkvalue(verb::Symbol, name::Symbol, x)
    _notvalue(x) && _argerror(verb, "a value must be a single value or a vector", x,
        "Pass a vector with one value per row (collect a generator first), " *
        "or wrap the value in a vector: name = [x].")
    !(x isa AbstractVector) && _istable(x) && _argerror(verb,
        "a value is a whole table", x,
        "To add one of its columns write name = pull(other, :col); " *
        "to combine tables use a join.")
    x === nothing && _nothing(verb, name)
end

_nothing(verb::Symbol, name::Symbol) = _argerror(verb,
    "a function returned nothing for $name", nothing,
    "Return a value; use missing for an absent one.")

_inputs(verb::Symbol, x::Union{Symbol,AbstractString}) = Symbol[Symbol(x)]
function _inputs(verb::Symbol, x::AbstractVector)
    ok = !isempty(x) && all(n -> n isa Union{Symbol,AbstractString}, x)
    ok || _badinputs(verb, x)
    Symbol[Symbol(n) for n in x]
end
_inputs(verb::Symbol, x) = _badinputs(verb, x)

_badinputs(verb::Symbol, x) = _argerror(verb,
    "the left side of => must be a column name or a non-empty vector of names", x,
    "Write :a => f or [:a, :b] => f.")

function _run(s::ColSpec, t::Table, verb::Symbol)
    if isempty(s.inputs)
        s.f isa Returns && return s.f(nothing)
        s.f isa _RowsFn && return s.f(nrow(t))
        return s.f(t)
    end
    s.f(AbstractVector[_column(t, c, verb) for c in s.inputs]...)
end

const _ACROSS_FNS = "Write a function, a vector of functions such as [sum, maximum], " *
    "or a NamedTuple such as (total = sum, top = maximum)."

_isfn(f) = f isa Union{Function,Each}

"""
    across(cols, fns; names = "{col}_{fn}")

A specification for [`mutate`](@ref) and [`summarize`](@ref) that applies the functions
`fns` to each column that `cols` picks, with one result column for each column and
function. `cols` is any column picker (see [`resolve`](@ref)). `fns` is a function, a
vector of functions or a `NamedTuple` of functions; as everywhere, a function gets a whole
column, so write `each(sqrt)` to apply `sqrt` to each element. `across` has no name of
its own and stands among the other specifications: `mutate(t, across(:a, cumsum))`.

`names` is the template of the result names. `{col}` is the name of the column and `{fn}`
the name of the function (`cumsum`) or its key in a `NamedTuple`. A lambda, and a
function that holds values (`Base.Fix2(+, 1)`, `f ∘ g`, `Returns(1)`), has no name: give
it one in a `NamedTuple`, or leave `{fn}` out of the template. A function meant for one
value (`ismissing`, `string`) is an error, as is one that changes its argument (`sort!`):
write `each(ismissing)` or `sort`.
Two results with one name are an error; `names = "{col}"` replaces the columns.

`across` picks the columns when the verb runs. In `mutate` every `across` runs before the
named specifications, whatever the order of writing. All its functions read the columns as
they were before it, so none reads the result of another; a later `across` and the named
specifications see its results. In
`summarize` the specifications are independent and `across` sees the columns of the table.
On a grouped table a picker (`everything()`, a predicate, `of_type`, `except`) leaves the
group columns out; a group column that you name is picked like any other. A picker that
picks no column adds nothing; a `summarize` left with no result is an error. `across` is
not allowed in `where`: write one condition on the columns yourself.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; a = [1.0, 4.0], b = [9.0, 16.0]);

julia> names(mutate(t, across([:a, :b], each(sqrt))))
4-element Vector{Symbol}:
 :a
 :b
 :a_sqrt
 :b_sqrt

julia> summarize(t, across(everything(), (lo = minimum, hi = maximum)))
1×4 Table
    a_lo     a_hi     b_lo     b_hi
 Float64  Float64  Float64  Float64
 ──────────────────────────────────
     1.0      4.0      9.0     16.0
```
"""
across(cols) = _argerror(:across, "needs the functions", cols,
    "Write across(cols, fns), for example across(:a, sum).")
function across(cols, fns; names = "{col}_{fn}")
    _ispicker(cols) || _notpicker(:across, cols)
    ok = fns isa AbstractVector ? !isempty(fns) && all(_isfn, fns) :
        fns isa NamedTuple ? !isempty(fns) && all(_isfn, values(fns)) : _isfn(fns)
    ok || _argerror(:across, "fns is not a function, a vector of functions or a " *
        "NamedTuple", fns, _ACROSS_FNS)
    names isa AbstractString || _argerror(:across, "names must be a string", names,
        "Write names = \"{col}_{fn}\".")
    Across(cols, fns, String(names))
end

# The placeholder is expanded once the table is known.
function _acrossspec(verb::Symbol, a::Across)
    verb === :where && _argerror(verb, "across is not available in a condition", a,
        "Write one condition on all the columns yourself, such as " *
        "where(t, [:a, :b] => (a, b) -> (a .> 0) .& (b .> 0)).")
    ColSpec(Symbol(""), Symbol[], a, ())
end

# Nothing for a lambda or a function that holds values.
_label(f::Function) = (n = String(nameof(f));
    startswith(n, "#") || fieldcount(typeof(f)) != 0 ? nothing : n)
_label(e::Each) = _label(e.f)
_fnpairs(f) = [(_label(f), f)]
_fnpairs(fs::AbstractVector) = [(_label(f), f) for f in fs]
_fnpairs(fs::NamedTuple) = [(String(k), f) for (k, f) in pairs(fs)]

# Each function gets a whole column, so these would mislead.
function _checkfn(f::Function)
    n = nameof(f)
    lo, hi = get(_WHOLE, n, (0, -1))
    lo <= 1 <= hi && _argerror(:across, "$n works on one value, not a whole column",
        Text(string(n)), "Write each($n) to apply it to each value.")
    _nobang(:across, f)
end
_checkfn(f) = nothing

# A bang function would change the input table's column.
function _nobang(verb::Symbol, f::Function)
    n = nameof(f)
    _isbang(n) && _argerror(verb, "$n changes its argument, the input table would " *
        "change", Text(string(n)), "Write $(String(n)[1:end-1]) or a function that " *
        "returns a new vector.")
    nothing
end
_nobang(verb::Symbol, f) = nothing
_nobangval(verb::Symbol, f) = (_nobang(verb, f); f)

function _outname(verb::Symbol, tpl::String, col::Symbol, label)::Symbol
    out = replace(tpl, r"\{[^{}]*\}" => tok -> begin
        tok == "{col}" && return String(col)
        tok == "{fn}" || _argerror(verb, "the names template has an unknown part",
            Text(tok), "Use {col} for the column and {fn} for the function.")
        label === nothing && _argerror(verb,
            "a lambda or a function that holds values has no name",
            Text("names = $(repr(tpl))"), "Name it in a NamedTuple such as " *
            "(up = x -> x + 1,), or leave {fn} out of names.")
        label
    end)
    isempty(out) && _argerror(verb, "a result name is empty",
        Text("names = $(repr(tpl))"), "Write names = \"{col}_{fn}\".")
    Symbol(out)
end

# skip: the group columns, which a picker leaves out.
function _across(a::Across, t::Table, verb::Symbol,
                 skip::Vector{Symbol})::Vector{ColSpec}
    picked = _resolve(verb, a.cols, t)
    a.cols isa Union{Symbol,AbstractString,AbstractVector} || filter!(!in(skip), picked)
    fns = _fnpairs(a.fns)
    foreach(p -> _checkfn(p[2]), fns)
    out = ColSpec[]
    seen = Set{Symbol}()
    for c in picked, (label, f) in fns
        name = _outname(verb, a.names, c, label)
        name in seen && _argerror(verb, "across makes two results with one name", name,
            "Change names so that each column and function gets its own name, " *
            "for example \"{col}_{fn}\".")
        push!(seen, name)
        push!(out, _spec(verb, name, c => f))
    end
    out
end

_unpack(s::ColSpec, t::Table, verb::Symbol, skip::Vector{Symbol}) = ColSpec[s]
_unpack(s::ColSpec{<:Across}, t::Table, verb::Symbol, skip::Vector{Symbol}) =
    _across(s.f, t, verb, skip)

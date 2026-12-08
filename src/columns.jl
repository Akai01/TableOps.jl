_firstarg(verb::Symbol, x, what::String, example::String) = _argerror(verb,
    "the first argument is neither a table nor $what", x,
    "Pass a table, or $example for the pipe form.")

_badvalue(verb::Symbol, key::Symbol, value) = _argerror(verb,
    "the value of $key must be a column name", value, "Write $verb(t; new = :old).")

_isname(x) = x isa Union{Symbol,AbstractString}

# A vector of non-names may be a row table, not a picker.
function _pickers(verb::Symbol, x, rest::Tuple, example::String)::Tuple
    _ispicker(x) && (!(x isa AbstractVector) || all(_isname, x)) ||
        _firstarg(verb, x, "a column picker", example)
    for p in rest
        _ispicker(p) || _notpicker(verb, p)
        p isa AbstractVector && foreach(n -> _isname(n) || _notnames(verb, n), p)
    end
    (x, rest...)
end

function _checkrenames(verb::Symbol, renames)
    for (new, old) in pairs(renames)
        _isname(old) || _badvalue(verb, new, old)
    end
end

"""
    select(t, picks...; new = :old, ...)
    select(picks...; new = :old, ...)

A table with the columns that `picks` pick, in the order they are picked,
followed by the keyword columns `new = :old`, each of which adds the column
`old` again under the name `new`. A column picked twice appears once; a column
that is both picked and renamed appears under both names. Columns are shared
with `t`, not copied. A pick is any column picker (see [`resolve`](@ref)); an
empty result or two columns with the same name is an error. The second form
returns a function of a table, for use with `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; a = [1, 2], b = ["x", "y"], c = [1.5, 2.5]);

julia> names(select(t, :c, :a))
2-element Vector{Symbol}:
 :c
 :a

julia> names(select(t, startswith("b"); total = :c))
2-element Vector{Symbol}:
 :b
 :total

julia> names(t |> select(:a))
1-element Vector{Symbol}:
 :a
```
"""
function select(x, rest...; kw...)
    _istable(x) && return _select(_table(x, :select), rest, kw)
    picks = _pickers(:select, x, rest, "pickers such as select(:a, :b)")
    _checkrenames(:select, kw)
    t -> select(_table(t, :select), picks...; kw...)
end

function select(; kw...)
    isempty(kw) && _nopicks()
    _checkrenames(:select, kw)
    t -> select(_table(t, :select); kw...)
end

_nopicks() = _argerror(:select, "no columns picked", Text("an empty selection"),
    "Name at least one column, or use everything() for all of them.")

function _select(t::Table, picks::Tuple, renames)::Table
    _checkrenames(:select, renames)
    cols = getfield(t, :columns)
    names = _pickall(:select, picks, t)
    idx = Int[_position(t, n, :select) for n in names]
    for (new, old) in pairs(renames)
        push!(idx, _position(t, Symbol(old), :select))
        push!(names, new)
    end
    isempty(idx) && _nopicks()
    d = _dupname(names)
    d === nothing || _argerror(:select, "two columns would have the same name", d,
        "Rename one of them or leave it out.")
    _newtable(names, AbstractVector[cols[i] for i in idx])
end

"""
    rename(t; new = :old, ...)
    rename(; new = :old, ...)

A table with the column `old` called `new`, for each keyword, in the same
place. Renames apply together, so `rename(t; a = :b, b = :a)` swaps two
names. Columns are shared with `t`, not copied. Giving a column two new
names, or two columns the same name, is an error. The second form returns a
function of a table, for use with `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; a = [1, 2], b = ["x", "y"], c = [1.5, 2.5]);

julia> names(rename(t; x = :a))
3-element Vector{Symbol}:
 :x
 :b
 :c

julia> names(t |> rename(; a = :b, b = :a))
3-element Vector{Symbol}:
 :b
 :a
 :c
```
"""
rename(t; kw...) = _rename(_table(t, :rename), kw)
function rename(; kw...)
    _checkrenames(:rename, kw)
    t -> rename(_table(t, :rename); kw...)
end
rename(p::Pair; kw...) = _renamepair(p)
rename(t, extra, more...; kw...) = _renamepair(extra)

_renamepair(p) = _argerror(:rename, "renames are keywords", p,
    "Write rename(t; new = :old).")

function _rename(t::Table, renames)::Table
    names = copy(getfield(t, :names))
    _checkrenames(:rename, renames)
    done = Dict{Int,Symbol}()
    for (new, old) in pairs(renames)
        i = _position(t, Symbol(old), :rename)
        if haskey(done, i)
            prev = done[i]
            _argerror(:rename, "a column cannot get two new names", Symbol(old),
                "Rename it once, then add a copy: mutate(rename(t; " *
                "$(_kwname(prev)) = $(repr(Symbol(old)))); " *
                "$(_kwname(new)) = $(repr(prev))).")
        end
        done[i] = new
        names[i] = new
    end
    d = _dupname(names)
    d === nothing || _argerror(:rename, "two columns would have the same name", d,
        "Rename the other one too, or drop it first with select.")
    _newtable(names, copy(getfield(t, :columns)))
end

"""
    relocate(t, picks...; before = nothing, after = nothing)
    relocate(picks...; before = nothing, after = nothing)

A table with the columns that `picks` pick moved to the front, in the order
they are picked, or just before the column `before`, or just after the column
`after`. The other columns keep their order. Columns are shared with `t`, not
copied. Giving both `before` and `after`, or an anchor that is one of the
moved columns, is an error. The second form returns a function of a table,
for use with `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; a = [1, 2], b = ["x", "y"], c = [1.5, 2.5]);

julia> names(relocate(t, :c))
3-element Vector{Symbol}:
 :c
 :a
 :b

julia> names(t |> relocate(:a; after = :b))
3-element Vector{Symbol}:
 :b
 :a
 :c
```
"""
function relocate(x, rest...; before = nothing, after = nothing)
    _istable(x) && return _relocate(_table(x, :relocate), rest, before, after)
    picks = _pickers(:relocate, x, rest, "pickers such as relocate(:a; after = :b)")
    _anchor(before, after)
    t -> relocate(_table(t, :relocate), picks...; before, after)
end

function relocate(; before = nothing, after = nothing)
    _anchor(before, after)
    t -> relocate(_table(t, :relocate); before, after)
end

function _anchor(before, after)::Union{Symbol,Nothing}
    before === nothing || after === nothing || _argerror(:relocate,
        "before and after cannot both be given",
        Text("before = $(repr(before)), after = $(repr(after))"),
        "Use only one of them.")
    anchor = before === nothing ? after : before
    anchor === nothing && return nothing
    _isname(anchor) || _argerror(:relocate, "the anchor must be a column name",
        anchor, "Write before = :a or after = :a.")
    Symbol(anchor)
end

function _relocate(t::Table, picks::Tuple, before, after)::Table
    anchor = _anchor(before, after)
    anchor === nothing || _position(t, anchor, :relocate)
    moved = _pickall(:relocate, picks, t)
    anchor in moved && _argerror(:relocate,
        "the anchor is also one of the columns to move", anchor,
        "Choose an anchor that stays where it is.")
    gone = Set(moved)
    rest = Symbol[n for n in getfield(t, :names) if !(n in gone)]
    order = if anchor === nothing
        vcat(moved, rest)
    else
        k = findfirst(==(anchor), rest)::Int
        cut = before === nothing ? k : k - 1
        vcat(rest[1:cut], moved, rest[cut + 1:end])
    end
    cols = getfield(t, :columns)
    _newtable(order, AbstractVector[cols[_position(t, n, :relocate)] for n in order])
end

"""
    pull(t, col)
    pull(col)

The column `col` (a `Symbol` or `String`) of `t` as a vector. The vector is
the one `t` holds, not a copy: changing it changes `t`. The second form
returns a function of a table, for use with `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; a = [1, 2], b = ["x", "y"]);

julia> pull(t, :b)
2-element Vector{String}:
 "x"
 "y"

julia> t |> pull(:a)
2-element Vector{Int64}:
 1
 2
```
"""
pull(t, col) = _pull(_table(t, :pull), col)
function pull(col)
    _colname(:pull, col)
    t -> pull(t, col)
end
pull() = _argerror(:pull, "a column is required", Text("no column"),
    "Write pull(t, :a), or t |> pull(:a).")

_colname(verb::Symbol, x::Union{Symbol,AbstractString}) = Symbol(x)
_colname(verb::Symbol, x) = _argerror(verb, "needs a column name", x,
    "Write pull(t, :a); to use a position write pull(t, names(t)[1]).")

_pull(t::Table, col)::AbstractVector = _column(t, _colname(:pull, col), :pull)

"""
    mutate(t, specs...; name = spec, ...)
    mutate(specs...; name = spec, ...)

A table with the columns that the keyword specifications compute, added at the
end, or replacing the column of the same name in its place. Specifications run
in the order written and each sees the table with all earlier results, so
`mutate(t; b = :a => each(x -> x + 1), c = :b)` works. The specifications are:

| Spec | Meaning |
|---|---|
| `name = :a` | a copy of column `a` |
| `name = :a => f` | `f(a)`, a function of the whole column |
| `name = [:a, :b] => f` | `f(a, b)` |
| `name = :a => each(f)` | `f` applied to each element of `a` |
| `name = t -> …` | a function of the table so far |
| `name = value` | a constant, repeated for every row |
| `name = vector` | a new column, one value per row |

A `Symbol` on the right of `name =` is a column, a `String` is a constant.
A result of length 1 is repeated for every row; any other length except the row
count is an error. A result that is not a `Vector` (a range, a view) is
copied into one. A result that is a column of the table is copied, so a column
that mutate makes never shares a vector with another column; a vector you
pass that is not a column of the table is kept as it is, not copied, as in
`Table`. A result with an abstract element
type, such as `Vector{Any}`, becomes a vector of the one concrete type it
holds (plus `missing`), or `Vector{Missing}` when it holds no value other than
`missing`. Fixed-size numbers of different types combine as described under
"Grouped tables" below, and any other mixture of types is an error. A tuple,
`NamedTuple`, matrix, set, dictionary, table, generator, `skipmissing`, `keys`, `values`
or other `Base.Iterators` iterator is an error, not a constant: write `name = [x]` to
put one in every row. `nothing` is an error too;
use `missing` for an absent value. Unchanged columns are shared with `t`.
A specification without a name, such as `mutate(t, :a => sum)`, is an error. The exception
is [`across`](@ref), which needs no name and makes several columns; it runs before the
named specifications.
A table with no columns has no rows. The second form returns a function of
a table, for use with `|>`.

# Grouped tables

On a [`GroupedTable`](@ref) every specification, a constant or a vector included,
is evaluated once per group, in group order. A column function gets views of the
group's rows (`SubArray`s; `collect` one if you need a `Vector`), a function of
the table gets a `Table` of those views. The views are of copies of the columns,
so changing them does not change the table. A result of length 1 is repeated for the group,
any other length must be the size of the group (a vector value too: with groups
of equal size it is repeated in every group), and later specifications see
earlier results. The result is grouped by the same index. A group column cannot
be changed. The results of the groups must have one element type (plus `missing`
if any group has it), except that fixed-size numbers (`Int8`–`Int128`,
`UInt8`–`UInt128`, `Float16`, `Float32`, `Float64`) of different types combine, within
a group or across groups: integers to the wider integer type (a signed and an unsigned
type to the smallest signed type that holds both; `UInt128` with a signed type is an
error, unless a float is also present), floats to the wider float, and integers with
floats to a float of at least `Float64`. An integer that `Float64` cannot hold exactly
(some beyond 2^53) is an error, and any other mix of types (`Bool`, `BigInt`,
`Rational`, `Complex`, a `String`) is an error. Across groups it names two groups; a mix
inside one group names that group; on a table that is not grouped it names none. If the
element type of every group's result is `Missing`, the column is a `Vector{Missing}`. A
grouped table with no rows has no groups: each specification then runs once on the empty
columns, as on a table with no rows, and a replaced column keeps its type.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; a = [1, 2], b = ["x", "y"], c = [1.5, 2.5]);

julia> pull(mutate(t; d = :a => each(x -> x + 1)), :d)
2-element Vector{Int64}:
 2
 3

julia> pull(mutate(t; total = [:a, :c] => (a, c) -> a .+ c), :total)
2-element Vector{Float64}:
 2.5
 4.5

julia> pull(mutate(t; region = "EU"), :region)
2-element Vector{String}:
 "EU"
 "EU"

julia> gt = group_by(Table(; g = ["b", "a", "b"], x = [1, 2, 3]), :g);

julia> pull(mutate(gt; total = :x => cumsum), :total)
3-element Vector{Int64}:
 1
 2
 4
```
"""
function mutate(x, rest...; kw...)
    if _istable(x)
        _mutate(_table(x, :mutate), _specs(:mutate, rest, kw))
    else
        _ispositional(x) || _firstarg(:mutate, x, "a column specification",
            "specifications such as mutate(c = :a)")
        specs = _specs(:mutate, (x, rest...), kw)
        t -> _mutate(_table(t, :mutate), specs)
    end
end

function mutate(; kw...)
    specs = _specs(:mutate, (), kw)
    t -> _mutate(_table(t, :mutate), specs)
end

function _mutate(t::Table, specs::Vector{ColSpec},
                 skip::Vector{Symbol} = Symbol[])::Table
    for s0 in specs
        t0 = t
        for s in _unpack(s0, t0, :mutate, skip)
            _nokeychange(s.name, skip)
            cols = getfield(t, :columns)
            v = _finish(:mutate, s.name, _run(s, t0, :mutate), nrow(t), isempty(cols))
            any(c -> c === v || Base.mightalias(c, v), cols) && (v = copy(v))
            t = _setcolumn(t, s.name, v)
        end
    end
    t
end

# grp is (gt, g) inside a group, else nothing.
function _finish(verb::Symbol, name::Symbol, r, n::Int, nocols::Bool,
                 grp = nothing, hint::String = "")::Vector
    v = _concrete(verb, name, _asvector(verb, name, r, n), grp)
    nonmissingtype(eltype(v)) === Nothing && _nothing(verb, name)
    if length(v) != n
        length(v) == 1 || _badlength(verb, name, length(v), n, nocols, grp, hint)
        v = _recycle(v, n)
    end
    v
end

function _asvector(verb::Symbol, name::Symbol, r, n::Int)::Vector
    r isa Vector && return r
    if r isa AbstractVector
        _checkaxes(verb, name, r)
        return Vector(r)
    end
    _checkvalue(verb, name, r)
    fill(r, n)
end

function _concrete(verb::Symbol, name::Symbol, v::Vector{T},
                   grp = nothing)::Vector where {T}
    U = nonmissingtype(T)
    (T === Missing || isconcretetype(U)) && return v
    S, miss, ints = _scantypes(verb, name, v, grp)
    S === nothing && return Vector{Missing}(v)
    S <: AbstractFloat && ints && _checkexact(verb, name, S, v, grp)
    _narrow(v, S, miss)
end

const _INTS = (Int8, Int16, Int32, Int64, Int128, UInt8, UInt16, UInt32, UInt64, UInt128)
const _FLOATS = (Float16, Float32, Float64)

# Order does not matter, so the whole set is looked at.
function _combine(types::Vector{Type})::Union{Type,Nothing}
    length(types) <= 1 && return isempty(types) ? Union{} : types[1]
    all(_istext, types) && return String
    all(_isnum, types) || return nothing
    fl = filter(in(_FLOATS), types)
    isempty(fl) || return reduce(promote_type, fl;
        init = length(fl) < length(types) ? Float64 : Float16)
    sg, us = filter(T -> T <: Signed, types), filter(T -> T <: Unsigned, types)
    isempty(us) && return reduce(promote_type, sg)
    isempty(sg) && return reduce(promote_type, us)
    w = max(maximum(sizeof, sg), 2 * maximum(sizeof, us))
    w > 16 ? nothing : _INTS[trailing_zeros(w) + 1]
end

_isnum(T::Type) = T in _INTS || T in _FLOATS

# Char and Symbol are not text.
_istext(T::Type) = T <: AbstractString

# Keeps each distinct type once, with its first place.
_note!(seen::Vector{Type}, at::Vector{Int}, U::Type, i::Int) =
    U in seen || (push!(seen, U); push!(at, i))

# The combined type, or the places of two that clash.
function _mergetypes(seen::Vector{Type})::Union{Type,Tuple{Int,Int}}
    T = _combine(seen)
    T === nothing || return T
    allnum = all(_isnum, seen)
    for j in 2:length(seen), i in 1:j - 1
        (allnum || !_isnum(seen[i]) || !_isnum(seen[j])) &&
            _combine(Type[seen[i], seen[j]]) === nothing && return (i, j)
    end
    # A set that fails to combine has a failing pair.
    error("unreachable: no clashing pair")
end

# Only an integer can lose its value in a float.
_maybeint(T::Type) = !(nonmissingtype(T) <: AbstractFloat)

_isexact(x, ::Type) = true
_isexact(x::Integer, ::Type{F}) where {F<:AbstractFloat} = F(x) == x

_inexact(verb::Symbol, name::Symbol, ::Type{F}, x, grp) where {F} =
    _argerror(verb, "an integer has no exact $F value",
        Text("$name holds $x" * _ingroup(grp)),
        "Convert the values yourself, or return only integers or only floats. " *
        "$F holds every integer up to 2^$(precision(F)).")

function _checkexact(verb::Symbol, name::Symbol, ::Type{F}, vals, grp) where {F}
    for x in vals
        _isexact(x, F) || _inexact(verb, name, F, x, grp)
    end
end

function _scantypes(verb::Symbol, name::Symbol, v::Vector, grp = nothing)
    seen, miss = Type[], false
    for x in v
        x === missing ? (miss = true) : typeof(x) in seen || push!(seen, typeof(x))
    end
    T = _mergetypes(seen)
    T isa Tuple && _argerror(verb, "a column mixes element types",
        Text("$name holds $(seen[T[1]]) and $(seen[T[2]])" * _ingroup(grp)),
        "Give the column one element type, for example by converting the values.")
    (T === Union{} ? nothing : T), miss, any(in(_INTS), seen)
end

_narrow(v::Vector, ::Type{S}, miss::Bool) where {S} =
    miss ? Vector{Union{Missing,S}}(v) : Vector{S}(v)

function _recycle(v::Vector{T}, n::Int)::Vector{T} where {T}
    out = Vector{T}(undef, n)
    fill!(out, v[1])
    out
end

_badlength(verb::Symbol, name::Symbol, len::Int, n::Int, nocols::Bool, grp = nothing,
           hint::String = "") =
    _argerror(verb, "a column has the wrong length",
    Text("$name has $len rows, the " *
         (grp === nothing ? "table" : "group $(_grplabel(grp))") * " has $n"),
    nocols ? "Build a table from vectors with Table(; name = vector)." :
    "Return a single value (repeated for every row) or exactly $(_values(n))." * hint)

function _setcolumn(t::Table, name::Symbol, v::Vector)::Table
    names, cols = copy(getfield(t, :names)), copy(getfield(t, :columns))
    i = get(getfield(t, :lookup), name, 0)
    if i == 0
        push!(names, name)
        push!(cols, v)
    else
        cols[i] = v
    end
    _newtable(names, cols)
end

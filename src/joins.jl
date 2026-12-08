# Joins: hash joins on the encoded keys.

const _RELATIONSHIPS = (:one_to_one, :one_to_many, :many_to_one, :many_to_many)

function _relationship(verb::Symbol, r)::Union{Symbol,Nothing}
    r === nothing && return nothing
    s = r isa Union{Symbol,AbstractString} ? Symbol(r) : :none
    s in _RELATIONSHIPS && return s
    _argerror(verb, "relationship is not one of the allowed values", r,
        "Write :one_to_one, :one_to_many, :many_to_one or :many_to_many, " *
        "or leave it out.")
end

function _suffix(verb::Symbol, s)::Tuple{String,String}
    ok = (s isa Tuple || s isa AbstractVector) && length(s) == 2 &&
        all(x -> x isa AbstractString, s)
    ok || _argerror(verb, "suffix must be two strings", s,
        "Write suffix = (\"_x\", \"_y\").")
    (String(s[1]), String(s[2]))
end

# The table whose columns a join reads.
_base(x::Table) = x
_base(p::PanelTable) = getfield(p, :table)
_base(gt::GroupedTable) = _base(getfield(gt, :parent))

# Columns that a rename would break.
_protected(::Table) = Symbol[]
_protected(p::PanelTable) = vcat(getfield(p, :id), getfield(p, :time))
_protected(gt::GroupedTable) = unique(vcat(getfield(gt, :keys),
    _protected(getfield(gt, :parent))))

_plain(verb::Symbol, x::Table) = x
_plain(verb::Symbol, p::PanelTable) = getfield(p, :table)
_plain(verb::Symbol, gt::GroupedTable) = _argerror(verb,
    "the result does not keep the groups", Text("a grouped table"),
    "Call ungroup first, join, and call group_by again after.")

function _bypairs(verb::Symbol, by)::Vector{Pair{Symbol,Symbol}}
    items = by isa Union{AbstractVector,Tuple} ? collect(Any, by) : Any[by]
    isempty(items) && _argerror(verb, "by names no key column", by,
        "Write by = :id, by = [:a, :b] or by = [:a => :b]; for every pair of rows use " *
        "cross_join.")
    out = Pair{Symbol,Symbol}[]
    for it in items
        if _isname(it)
            push!(out, Symbol(it) => Symbol(it))
        elseif it isa Pair && _isname(it.first) && _isname(it.second)
            push!(out, Symbol(it.first) => Symbol(it.second))
        else
            _argerror(verb, "by must name key columns", it,
                "Write by = :id, by = [:a, :b] or by = [:a => :b] for a key with " *
                "another name on the right.")
        end
    end
    out
end

function _nobycols(verb::Symbol, x::Table, y::Table)
    shared = Symbol[n for n in getfield(x, :names) if n in getfield(y, :names)]
    isempty(shared) ? _argerror(verb, "by is required",
        Text("by was not given and the tables share no column"),
        "Name the key columns of both tables, for example by = [:id => :customer_id].") :
        _argerror(verb, "by is required",
            Text("by was not given (shared columns: $(join(repr.(shared), ", ")))"),
            "Name the key columns, for example by = $(repr(shared[1])); a join never " *
            "guesses its key.")
end

function _checkkeys(verb::Symbol, side::String, names::Vector{Symbol}, keys::Vector{Symbol})
    for k in keys
        k in names && continue
        near = _suggest(k, names)
        _argerror(verb, "a key column is not in the $side table", k,
            near === nothing ? _available(names) : "Did you mean $(repr(near))?")
    end
    d = _dupname(keys)
    d === nothing || _argerror(verb, "a key column is named twice on the $side side", d,
        "Name each key column once.")
end

# The key type, without missing.
function _keytype(verb::Symbol, ln::Symbol, rn::Symbol, lc::AbstractVector,
                  rc::AbstractVector)::Type
    A, B = nonmissingtype(eltype(lc)), nonmissingtype(eltype(rc))
    A === B && return A
    A === Union{} && return B
    B === Union{} && return A
    A <: AbstractString && B <: AbstractString && return String
    _joined(verb, ln == rn ? "the key column $ln" : "the key columns $ln and $rn", A, B)
end

# The column as the key type; floats must be exact.
function _keycol(verb::Symbol, name::Symbol, col::AbstractVector,
                 ::Type{T})::AbstractVector where {T}
    S = nonmissingtype(eltype(col))
    S === T && return col
    if T <: AbstractFloat && S <: Integer
        for x in col
            _isexact(x, T) || _argerror(verb, "an integer key has no exact $T value",
                Text("$name holds $x"),
                "Convert the key columns to one type yourself; $T holds every integer " *
                "up to 2^$(precision(T)).")
        end
    end
    Missing <: eltype(col) ? _convmiss(T, col) : T[convert(T, x) for x in col]
end

_convmiss(::Type{T}, col::AbstractVector) where {T} =
    Union{Missing,T}[x === missing ? missing : convert(T, x) for x in col]

# A key that can be missing in the result.
function _keyelt(kind::Symbol, mm::Bool, ::Type{T}, lc::AbstractVector,
                 rc::AbstractVector)::Type where {T}
    T === Union{} && return Missing
    miss = Missing <: eltype(lc) || Missing <: eltype(rc)
    miss && !(kind === :inner && !mm) ? Union{Missing,T} : T
end

# The key columns of both tables as one type per pair.
function _joinkeys(verb::Symbol, x::Table, y::Table, by)
    by === nothing && _nobycols(verb, x, y)
    pairs = _bypairs(verb, by)
    lk, rk = Symbol[p.first for p in pairs], Symbol[p.second for p in pairs]
    _checkkeys(verb, "left", getfield(x, :names), lk)
    _checkkeys(verb, "right", getfield(y, :names), rk)
    lraw = AbstractVector[_column(x, n, verb) for n in lk]
    rraw = AbstractVector[_column(y, n, verb) for n in rk]
    T = Type[_keytype(verb, lk[i], rk[i], lraw[i], rraw[i]) for i in eachindex(lk)]
    lcols = AbstractVector[_keycol(verb, lk[i], lraw[i], T[i]) for i in eachindex(lk)]
    rcols = AbstractVector[_keycol(verb, rk[i], rraw[i], T[i]) for i in eachindex(lk)]
    (; lk, rk, T, lcols, rcols)
end

function _joinopts(verb::Symbol, relationship, match_missing, suffix)
    _relationship(verb, relationship), _checkflag(verb, :match_missing, match_missing),
        _suffix(verb, suffix)
end

function _count(codes::Vector{Int}, k::Int)::Vector{Int}
    cnt = zeros(Int, k)
    for c in codes
        c > 0 && (cnt[c] += 1)
    end
    cnt
end

# Matches in the order of the right table.
function _expandrows(lc::Vector{Int}, rc::Vector{Int}, rcnt::Vector{Int},
                     lcnt::Vector{Int}, left::Bool, right::Bool, total::Int)
    k = length(rcnt)
    rstart = Vector{Int}(undef, k + 1)
    s = 1
    for c in 1:k
        rstart[c] = s
        s += rcnt[c]
    end
    rstart[k + 1] = s
    next = copy(rstart)
    rperm = Vector{Int}(undef, s - 1)
    for j in eachindex(rc)
        c = rc[j]
        c > 0 && (rperm[next[c]] = j; next[c] += 1)
    end
    lrows = Vector{Int}(undef, total)
    rrows = Vector{Int}(undef, total)
    o = 0
    for i in eachindex(lc)
        c = lc[i]
        r = c == 0 ? 0 : rcnt[c]
        if r == 0
            left && (o += 1; lrows[o] = i; rrows[o] = 0)
        else
            for q in rstart[c]:(rstart[c + 1] - 1)
                o += 1
                lrows[o] = i
                rrows[o] = rperm[q]
            end
        end
    end
    if right
        for j in eachindex(rc)
            c = rc[j]
            (c == 0 || lcnt[c] == 0) && (o += 1; lrows[o] = 0; rrows[o] = j)
        end
    end
    lrows, rrows
end

function _outsize(lc::Vector{Int}, rc::Vector{Int}, rcnt::Vector{Int}, lcnt::Vector{Int},
                  left::Bool, right::Bool)::Int128
    n = Int128(0)
    for c in lc
        r = c == 0 ? 0 : rcnt[c]
        n += r == 0 ? (left ? 1 : 0) : r
    end
    if right
        for c in rc
            (c == 0 || lcnt[c] == 0) && (n += 1)
        end
    end
    n
end

# Unmatched rows read missing, so the column can hold it.
function _gather0(::Type{E}, col::AbstractVector, rows::Vector{Int})::Vector{E} where {E}
    out = Vector{E}(undef, length(rows))
    for (k, r) in enumerate(rows)
        v = r == 0 ? missing : col[r]
        @inbounds out[k] = v
    end
    out
end

function _keyboth(::Type{E}, lk::AbstractVector, rk::AbstractVector, lrows::Vector{Int},
                  rrows::Vector{Int})::Vector{E} where {E}
    out = Vector{E}(undef, length(lrows))
    for i in eachindex(lrows)
        v = lrows[i] == 0 ? rk[rrows[i]] : lk[lrows[i]]
        @inbounds out[i] = v
    end
    out
end

_withmissing(col::AbstractVector) = Union{Missing,eltype(col)}

# Every row once, in order: the column is shared.
_isidentity(rows::Vector{Int}, n::Int) =
    length(rows) == n && all(i -> @inbounds(rows[i] == i), 1:n)

_pick(col::AbstractVector, rows::Vector{Int}) =
    _isidentity(rows, length(col)) ? col : _gather(col, rows)

function _pickt(t::Table, rows::Vector{Int})::Table
    _isidentity(rows, nrow(t)) &&
        return _newtable(copy(getfield(t, :names)), copy(getfield(t, :columns)))
    _take(t, rows)
end

# Result names: a clash gets a suffix, never silently.
function _outnames(verb::Symbol, lnames::Vector{Symbol}, lkeys::Vector{Symbol},
                   rnames::Vector{Symbol}, suffix::Tuple{String,String},
                   protected::Vector{Symbol})
    lset, rset = Set(lnames), Set(rnames)
    lout = Symbol[]
    for n in lnames
        if n in lkeys || !(n in rset)
            push!(lout, n)
        else
            n in protected && !isempty(suffix[1]) && _argerror(verb,
                "the suffix would rename a column that the panel or the groups need", n,
                "Rename the column in the right table first, for example " *
                "rename(y, new_name = $(repr(n))).")
            push!(lout, Symbol(n, suffix[1]))
        end
    end
    rout = Symbol[n in lset ? Symbol(n, suffix[2]) : n for n in rnames]
    all = vcat(lout, rout)
    d = _dupname(all)
    d === nothing || _argerror(verb, "the suffixes make two columns with one name", d,
        "Choose other suffixes, for example suffix = (\"_left\", \"_right\"), or " *
        "rename a column first.")
    lout, rout
end

# The join of two plain tables, and each row's left row.
function _joinpair(verb::Symbol, kind::Symbol, x::Table, y::Table, by, rel, mm::Bool,
                   suffix::Tuple{String,String}, protected::Vector{Symbol})
    K = _joinkeys(verb, x, y, by)
    _checkrel(verb, rel, x, y, K.lk, K.rk, K.lcols, K.rcols, mm)
    lc, rc, k = encode_keys(K.lcols, K.rcols; match_missing = mm)
    xn, yn = getfield(x, :names), getfield(y, :names)
    rnon = Symbol[n for n in yn if !(n in K.rk)]
    lout, rout = _outnames(verb, xn, K.lk, rnon, suffix, protected)
    keepl, keepr = kind === :left || kind === :full, kind === :right || kind === :full
    rcnt = _count(rc, k)
    many = rel === nothing && any(>(1), rcnt)
    lcnt = keepr || many ? _count(lc, k) : Int[]
    many && _checkmany(verb, x, K.lk, lc, lcnt, rcnt)
    total = _outsize(lc, rc, rcnt, lcnt, keepl, keepr)
    _checksize(verb, total, length(lout) + length(rout))
    lrows, rrows = _expandrows(lc, rc, rcnt, lcnt, keepl, keepr, Int(total))
    cols = AbstractVector[]
    kpos = Dict{Symbol,Int}(n => i for (i, n) in enumerate(K.lk))
    for n in xn
        col = _column(x, n, verb)
        i = get(kpos, n, 0)
        if i > 0
            E = _keyelt(kind, mm, K.T[i], col, _column(y, K.rk[i], verb))
            push!(cols, keepr ? _keyboth(E, K.lcols[i], K.rcols[i], lrows, rrows) :
                eltype(K.lcols[i]) === E ? _pick(K.lcols[i], lrows) :
                _gather0(E, K.lcols[i], lrows))
        else
            push!(cols, keepr ? _gather0(_withmissing(col), col, lrows) : _pick(col, lrows))
        end
    end
    for n in rnon
        col = _column(y, n, verb)
        push!(cols, keepl ? _gather0(_withmissing(col), col, rrows) : _gather(col, rrows))
    end
    _newtable(vcat(lout, rout), cols), lrows
end

_wrap(verb::Symbol, x::Table, t::Table, rows::Vector{Int}) = t

function _join(verb::Symbol, kind::Symbol, x, y, by, relationship, match_missing, suffix)
    rel, mm, suf = _joinopts(verb, relationship, match_missing, suffix)
    xt, yt = _table(x, verb), _base(_table(y, verb))
    if kind === :inner || kind === :left
        t, rows = _joinpair(verb, kind, _base(xt), yt, by, rel, mm, suf, _protected(xt))
        return _wrap(verb, xt, t, rows)
    end
    _joinpair(verb, kind, _plain(verb, xt) |> _base, yt, by, rel, mm, suf, Symbol[])[1]
end

for (verb, kind) in ((:inner_join, :inner), (:left_join, :left), (:right_join, :right),
                     (:full_join, :full))
    @eval begin
        function $verb(x, y; by = nothing, relationship = nothing, match_missing = false,
                       suffix = ("_x", "_y"))
            _join($(QuoteNode(verb)), $(QuoteNode(kind)), x, y, by, relationship,
                  match_missing, suffix)
        end
        function $verb(y; by = nothing, relationship = nothing, match_missing = false,
                       suffix = ("_x", "_y"))
            _joinopts($(QuoteNode(verb)), relationship, match_missing, suffix)
            yt = _table(y, $(QuoteNode(verb)))
            x -> _join($(QuoteNode(verb)), $(QuoteNode(kind)), x, yt, by, relationship,
                       match_missing, suffix)
        end
    end
end

"""
    inner_join(x, y; by, relationship = nothing,
        match_missing = false, suffix = ("_x", "_y"))
    inner_join(y; by, relationship = nothing,
        match_missing = false, suffix = ("_x", "_y"))

The rows of `x` that have a match in `y`, with the columns of both: the columns of `x`, then
the columns of `y` that are not keys. A key column appears once, under its name in `x`. The
rows keep the order of `x`, and the matches of one row of `x` come in the order of `y`; a
row of `x` with several matches is repeated. `x` and `y` are any Tables.jl tables, and the
result is a [`Table`](@ref). The second form returns a function of `x`, for `|>`.

`by` is required, because a join never guesses its key: `by = :id`, `by = [:a, :b]`, or
`by = [:a => :b]` when the key is called `b` in `y` (names and pairs can be mixed). The
error without it lists the columns that the tables share.

Keys are compared as `isequal` compares them, except that `-0.0` and `0.0` are one key.
`NaN` matches `NaN`. A `missing` key matches nothing, as SQL `NULL` does, unless
`match_missing = true`. Key columns of different number types combine as in
[`mutate`](@ref): `Int` with `Float64` is `Float64`, and an integer that has no exact
`Float64` is an error; text of different types (`String`, `SubString`, the strings of
CSV.jl) is one text type; any other mix is an error. A key column can hold `missing` in the
result when one of the two can, except in an `inner_join` that does not match `missing`.

A key that occurs more than once on both sides would multiply rows, so it is an error that
shows one such key. `relationship = :many_to_many` allows it. `:one_to_one`, `:one_to_many`
and `:many_to_one` (the first word is `x`) are checked against the whole tables: the keys of
the side called one must be unique, whether or not they find a match. Rows with a `missing`
key do not count unless `match_missing = true`.

A column of `y` that has the name of a column of `x` gets the first suffix on the side of
`x` (a key keeps its name) and the second on the side of `y`; `suffix = ("", "_y")` leaves
the column of `x` as it is. Two columns with one name after that are an error.

A [`PanelTable`](@ref) `x` stays a panel; a join that repeats an (id, time) pair, or a
suffix that would rename its id or time column, is an error. A [`GroupedTable`](@ref) `x`
keeps its groups. A panel or grouped `y` is used as a table.

# Examples
```jldoctest
julia> using TableOps

julia> orders = Table(; id = [1, 2, 3, 2], item = ["a", "b", "c", "d"]);

julia> customers = Table(; id = [2, 3, 4], name = ["Ann", "Bo", "Cy"]);

julia> r = inner_join(orders, customers; by = :id);

julia> names(r)
3-element Vector{Symbol}:
 :id
 :item
 :name

julia> r.name
3-element Vector{String}:
 "Ann"
 "Bo"
 "Ann"

julia> r2 = customers |> inner_join(orders; by = :id, relationship = :one_to_many);

julia> r2.item
3-element Vector{String}:
 "b"
 "d"
 "c"
```
"""
inner_join

"""
    left_join(x, y; by, relationship = nothing,
        match_missing = false, suffix = ("_x", "_y"))
    left_join(y; by, relationship = nothing,
        match_missing = false, suffix = ("_x", "_y"))

Every row of `x`, with the columns of `y` that match it; a row without a match has `missing`
in those columns, which therefore hold `Union{Missing,T}` whether or not a row is unmatched
(the type comes from the verb, not from the data). The rows and their order are those of
[`inner_join`](@ref) plus the unmatched rows of `x` in their place, and `by`,
`relationship`, `match_missing`, `suffix`, panels and groups work as described there.

# Examples
```jldoctest
julia> using TableOps

julia> orders = Table(; id = [1, 2, 3, 2], item = ["a", "b", "c", "d"]);

julia> customers = Table(; id = [2, 3, 4], name = ["Ann", "Bo", "Cy"]);

julia> r = left_join(orders, customers; by = :id);

julia> r.name
4-element Vector{Union{Missing, String}}:
 missing
 "Ann"
 "Bo"
 "Ann"
```
"""
left_join

"""
    right_join(x, y; by, relationship = nothing,
        match_missing = false, suffix = ("_x", "_y"))
    right_join(y; by, relationship = nothing,
        match_missing = false, suffix = ("_x", "_y"))

The rows of [`inner_join`](@ref), then the rows of `y` that no row of `x` matches, in the
order of `y`; those have `missing` in the columns of `x`, and their key is the key of `y`,
under the name it has in `x`. The result is a plain `Table`, also for a [`PanelTable`](@ref)
`x`; a grouped `x` is an error, because the new rows have no group. See `inner_join` for the
arguments.

# Examples
```jldoctest
julia> using TableOps

julia> orders = Table(; id = [1, 2, 3, 2], item = ["a", "b", "c", "d"]);

julia> customers = Table(; id = [2, 3, 4], name = ["Ann", "Bo", "Cy"]);

julia> r = right_join(orders, customers; by = :id);

julia> r.id, r.item
([2, 3, 2, 4], Union{Missing, String}["b", "c", "d", missing])
```
"""
right_join

"""
    full_join(x, y; by, relationship = nothing,
        match_missing = false, suffix = ("_x", "_y"))
    full_join(y; by, relationship = nothing,
        match_missing = false, suffix = ("_x", "_y"))

The rows of [`left_join`](@ref), then the rows of `y` that no row of `x` matches, in the
order of `y`. The columns of both can hold `missing`. The result is a plain `Table`, also
for a [`PanelTable`](@ref) `x`; a grouped `x` is an error. See `inner_join` for the
arguments.

# Examples
```jldoctest
julia> using TableOps

julia> orders = Table(; id = [1, 2, 3, 2], item = ["a", "b", "c", "d"]);

julia> customers = Table(; id = [2, 3, 4], name = ["Ann", "Bo", "Cy"]);

julia> r = full_join(orders, customers; by = :id);

julia> r.id
5-element Vector{Int64}:
 1
 2
 3
 2
 4
```
"""
full_join

# The first repeated key of one table, or nothing.
function _firstdup(cols::Vector{AbstractVector}, mm::Bool)::Union{Nothing,Tuple{Int,Int}}
    codes, k, _ = encode_keys(cols; sort = false)
    skip = mm ? nothing : _missingrows(cols)
    seen = zeros(Int, k)
    for i in eachindex(codes)
        skip !== nothing && skip[i] && continue
        c = codes[i]
        seen[c] == 0 || return (seen[c], i)
        seen[c] = i
    end
    nothing
end

function _missingrows(cols::Vector{AbstractVector})::Union{Nothing,Vector{Bool}}
    out = nothing
    for c in cols
        Missing <: eltype(c) || continue
        out === nothing && (out = fill(false, length(c)))
        for i in eachindex(c)
            c[i] === missing && (out[i] = true)
        end
    end
    out
end

_sidename(left::Bool) = left ? "left" : "right"

function _notunique(verb::Symbol, rel::Symbol, left::Bool, t::Table, keys::Vector{Symbol},
                    a::Int, b::Int)
    _argerror(verb, "the $(_sidename(left)) keys are not unique, which " *
        "relationship = $(repr(rel)) needs",
        Text("$(_rowlabel(t, keys, a)) in rows $a and $b of the $(_sidename(left)) table"),
        "Remove the repeats first (for example with distinct), or declare the " *
        "relationship the data has.")
end

function _checkrel(verb::Symbol, rel::Union{Symbol,Nothing}, x::Table, y::Table,
                   lk::Vector{Symbol}, rk::Vector{Symbol}, lcols::Vector{AbstractVector},
                   rcols::Vector{AbstractVector}, mm::Bool)
    rel === :many_to_many && return
    if rel === :one_to_one || rel === :one_to_many
        d = _firstdup(lcols, mm)
        d === nothing || _notunique(verb, rel, true, x, lk, d[1], d[2])
    end
    if rel === :one_to_one || rel === :many_to_one
        d = _firstdup(rcols, mm)
        d === nothing || _notunique(verb, rel, false, y, rk, d[1], d[2])
    end
end

# A key on both sides more than once multiplies rows.
function _checkmany(verb::Symbol, x::Table, lk::Vector{Symbol}, lc::Vector{Int},
                    lcnt::Vector{Int}, rcnt::Vector{Int})
    for i in eachindex(lc)
        c = lc[i]
        (c > 0 && lcnt[c] > 1 && rcnt[c] > 1) || continue
        _argerror(verb, "a key occurs more than once on both sides, so the join " *
            "would multiply rows",
            Text("$(_rowlabel(x, lk, i)): $(_rows(lcnt[c])) on the left, " *
                 "$(_rows(rcnt[c])) on the right"),
            "Declare relationship = :many_to_many if that is intended, or make the " *
            "keys of one side unique first (for example with distinct).")
    end
end

const _ROWBYTES = 8

# The result must fit in memory, before it is built.
function _checksize(verb::Symbol, rows::Integer, ncols::Int)
    need = Int128(rows) * _ROWBYTES * (ncols + 2)
    need <= Int128(Sys.total_memory()) && return
    _argerror(verb, "the result would not fit in memory",
        Text("$(_rows(rows)) with $ncols column$(ncols == 1 ? "" : "s")"),
        "Join on a key, filter or summarize the tables first, or use semi_join.")
end

function _semirows(lc::Vector{Int}, rc::Vector{Int}, k::Int, keep::Bool)::Vector{Int}
    has = falses(k)
    for c in rc
        c > 0 && (has[c] = true)
    end
    kept(c) = (c > 0 && has[c]) == keep
    rows = Vector{Int}(undef, count(kept, lc))
    o = 0
    for i in eachindex(lc)
        kept(lc[i]) && (rows[o += 1] = i)
    end
    rows
end

function _semi(verb::Symbol, keep::Bool, x, y, by, mm::Bool)
    xt, yt = _table(x, verb), _base(_table(y, verb))
    xb = _base(xt)
    K = _joinkeys(verb, xb, yt, by)
    lc, rc, k = encode_keys(K.lcols, K.rcols; match_missing = mm)
    rows = _semirows(lc, rc, k, keep)
    _wrap(verb, xt, _pickt(xb, rows), rows)
end

function _cross(verb::Symbol, x, y, suffix)
    suf = _suffix(verb, suffix)
    xt, yt = _base(_plain(verb, _table(x, verb))), _base(_table(y, verb))
    n, m = nrow(xt), nrow(yt)
    xn, yn = getfield(xt, :names), getfield(yt, :names)
    lout, rout = _outnames(verb, xn, Symbol[], yn, suf, Symbol[])
    _checksize(verb, Int128(n) * m, length(xn) + length(yn))
    lrows = repeat(collect(1:n); inner = m)
    rrows = repeat(collect(1:m); outer = n)
    cols = AbstractVector[_pick(getfield(xt, :columns)[i], lrows) for i in eachindex(xn)]
    for i in eachindex(yn)
        push!(cols, _pick(getfield(yt, :columns)[i], rrows))
    end
    _newtable(vcat(lout, rout), cols)
end

for (verb, keep) in ((:semi_join, true), (:anti_join, false))
    @eval begin
        function $verb(x, y; by = nothing, match_missing = false)
            _semi($(QuoteNode(verb)), $keep, x, y, by,
                  _checkflag($(QuoteNode(verb)), :match_missing, match_missing))
        end
        function $verb(y; by = nothing, match_missing = false)
            mm = _checkflag($(QuoteNode(verb)), :match_missing, match_missing)
            yt = _table(y, $(QuoteNode(verb)))
            x -> _semi($(QuoteNode(verb)), $keep, x, yt, by, mm)
        end
    end
end

cross_join(x, y; suffix = ("_x", "_y")) = _cross(:cross_join, x, y, suffix)
function cross_join(y; suffix = ("_x", "_y"))
    _suffix(:cross_join, suffix)
    yt = _table(y, :cross_join)
    x -> _cross(:cross_join, x, yt, suffix)
end

"""
    semi_join(x, y; by, match_missing = false)
    semi_join(y; by, match_missing = false)

The rows of `x` that have a match in `y`, once each, in the order of `x`, with the columns
of `x` only (the SQL `WHERE x IN (SELECT …)`). Nothing from `y` is added, so no row is
repeated and there is no `relationship` to declare. A [`PanelTable`](@ref) or
[`GroupedTable`](@ref) `x` is kept. See [`inner_join`](@ref) for `by` and how keys are
compared.

# Examples
```jldoctest
julia> using TableOps

julia> orders = Table(; id = [1, 2, 3, 2], item = ["a", "b", "c", "d"]);

julia> customers = Table(; id = [2, 3, 4], name = ["Ann", "Bo", "Cy"]);

julia> semi_join(orders, customers; by = :id).item
3-element Vector{String}:
 "b"
 "c"
 "d"
```
"""
semi_join

"""
    anti_join(x, y; by, match_missing = false)
    anti_join(y; by, match_missing = false)

The rows of `x` that have no match in `y`, in the order of `x`, with the columns of `x`
only. A row whose key is `missing` has no match (unless `match_missing = true`), so it is
kept: this is the SQL `WHERE NOT EXISTS (SELECT …)`. SQL's `NOT IN` differs: it returns no
row at all when the subquery holds a `NULL`. See [`semi_join`](@ref) and
[`inner_join`](@ref).

# Examples
```jldoctest
julia> using TableOps

julia> orders = Table(; id = [1, 2, 3, 2], item = ["a", "b", "c", "d"]);

julia> customers = Table(; id = [2, 3, 4], name = ["Ann", "Bo", "Cy"]);

julia> anti_join(orders, customers; by = :id).item
1-element Vector{String}:
 "a"
```
"""
anti_join

"""
    cross_join(x, y; suffix = ("_x", "_y"))
    cross_join(y; suffix = ("_x", "_y"))

Every row of `x` with every row of `y`: `nrow(x) * nrow(y)` rows, in the order of `x` and
then `y`, with the columns of `x` and then those of `y`. A name in both gets the suffixes.
A result that would not fit in the memory of the machine is an error, raised before
anything is allocated. The result is a plain `Table`; a grouped `x` is an error.

# Examples
```jldoctest
julia> using TableOps

julia> r = cross_join(Table(; a = [1, 2]), Table(; b = ["x", "y"]));

julia> r.a, r.b
([1, 1, 2, 2], ["x", "y", "x", "y"])
```
"""
cross_join

# Left rows are in order, so a repeat is adjacent.
function _wrap(verb::Symbol, p::PanelTable, t::Table, rows::Vector{Int})
    id, tm = getfield(p, :id), getfield(p, :time)
    for j in 2:length(rows)
        rows[j] == rows[j - 1] || continue
        _argerror(verb, "a left row matches several right rows, so the result would " *
            "hold an (id, time) pair twice",
            Text("$(_rowlabel(getfield(p, :table), vcat(id, tm), rows[j])) " *
                 "in row $(rows[j])"),
            "A panel has one row for each pair: make the keys of the right table " *
            "unique first (for example with distinct), or call as_table first.")
    end
    PanelTable(t, id, tm, _series(t, id))
end

_wrap(verb::Symbol, gt::GroupedTable, t::Table, rows::Vector{Int}) =
    _regroup(gt, _wrap(verb, getfield(gt, :parent), t, rows), rows)

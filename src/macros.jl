# Names that are never columns inside a macro expression.
const _RESERVED = (:missing, :nothing, :end, :begin)

const _DOT = Dict{Symbol,Symbol}(op => Symbol(".", op) for op in
    (:+, :-, :*, :/, :^, :%, :÷, :(==), :(!=), :≠, :<, :(<=), :≤, :>, :(>=), :≥, :!,
     :(&), :(|), :⊻, :≈, :≉))

# Calls that take one value; a column gives one answer.
# The pair is the least and the most positional arguments.
const _WHOLE = Dict{Symbol,Tuple{Int,Int}}(
    [f => (1, 1) for f in (:ismissing, :isnothing, :iszero, :isreal, :isunordered, :isascii,
        :ispath, :isfile, :isdir, :islink, :isfifo, :issocket, :isblockdev, :ischardev,
        :ismount, :issetuid, :issetgid, :issticky, :isbits, :isimmutable, :ismutable,
        :isabstracttype, :isbitstype, :isconcretetype, :isdispatchtuple,
        :ismutabletype, :isprimitivetype, :isstructtype, :issingletontype)]...,
    [f => (2, 2) for f in (:isequal, :isless, :isapprox, :isa)]...,
    [f => (1, typemax(Int)) for f in (:coalesce, :something, :string, :repr)]...,
    :cmp => (2, typemax(Int)), :get => (2, typemax(Int)), :haskey => (2, 2),
    :max => (2, typemax(Int)), :min => (2, typemax(Int)), :minmax => (2, 2),
    :clamp => (3, 3))

# x += y is x = x .+ y, not .+=, which changes the column.
const _COMPOUND = Dict{Symbol,Symbol}(Symbol(op, "=") => op for op in
    (:+, :-, :*, :/, :^, :%, :÷, :&, :|, :⊻))

# What the rewriter found.
mutable struct _Ctx
    names::Vector{Symbol}
    forced::Vector{Symbol}
    holes::Vector{Any}
    fnholes::Vector{Int}
    calls::Vector{Any}
    usesn::Bool
    depth::Int
    verb::Symbol
    notrap::Bool
    locals::Dict{Symbol,Any}
    assigned::Vector{Symbol}
    known::Vector{Symbol}
end
_Ctx(verb::Symbol = :macro) = _Ctx(Symbol[], Symbol[], Any[], Int[], Any[], false, 0,
    verb, false, Dict{Symbol,Any}(), Symbol[], Symbol[])

# A name assigned and not bound yet is local to its scope.
function _noteassign!(ctx::_Ctx, target, bound::Set{Symbol})
    for n in _bindnames(target)
        (n in bound || n in ctx.assigned || n in _RESERVED) || push!(ctx.assigned, n)
    end
end

# Run f, collecting the names it assigns.
function _scope(f::Function, ctx::_Ctx)
    old = ctx.assigned
    ctx.assigned = Symbol[]
    r = f()
    mine = ctx.assigned
    ctx.assigned = old
    r, mine
end

# A name read anywhere in the expression is not local.
_unread(names, ctx::_Ctx) = filter(n -> !(n in ctx.names || n in ctx.known), names)

_withlocals(body, names) =
    isempty(names) ? body : Expr(:block, Expr(:local, names...), body)

# The first assignment or ! call in e; $ is an escape.
function _findassign(e)
    e isa Expr || return nothing
    h = e.head
    h in (:quote, :$) && return nothing
    endswith(string(h), "=") && return e
    if h === :call || (h === :. && length(e.args) == 2 && Meta.isexpr(e.args[2], :tuple))
        f = e.args[1]
        _ispath(f) && _isbang(_lastname(f)) && return e
        f in (:|>, :.|>) && length(e.args) == 3 && _ispath(e.args[3]) &&
            _isbang(_lastname(e.args[3])) && return e
    end
    if h === :generator
        r = _findassign(e.args[1])
        r === nothing || return r
        return _findspec(e.args[2:end])
    end
    if h === :let
        bs = e.args[1]
        bs = bs isa Expr && bs.head === :block ? bs.args : [bs]
        for b in bs
            r = _findassign(Meta.isexpr(b, :(=)) ? b.args[2] : b)
            r === nothing || return r
        end
        return _findassign(e.args[2])
    end
    for a in e.args
        r = _findassign(a)
        r === nothing || return r
    end
    nothing
end

# The iterators of a generator bind, they do not assign.
function _findspec(specs)
    for sp in specs
        if Meta.isexpr(sp, :filter)
            r = _findassign(sp.args[1])
            r === nothing && (r = _findspec(sp.args[2:end]))
        elseif Meta.isexpr(sp, :(=))
            r = _findassign(sp.args[2])
        else
            r = _findassign(sp)
        end
        r === nothing || return r
    end
    nothing
end

# Every branch runs for every row, so no change is allowed.
function _nobranch(e::Expr, ctx::_Ctx)
    a = _findassign(e)
    a === nothing && return
    _argerror(ctx.verb, "an assignment or a ! call inside a condition or branch is " *
        "not supported in an expression", Text(_gottext(a)), "Both branches run for " *
        "every row. Compute the values before, for example a = …; b = …; c ? a : b.")
end

_addcall!(ctx::_Ctx, f) = (f in ctx.calls || push!(ctx.calls, f); nothing)

# The name a path starts with: a.b.c is a.
_root(e) = e isa Symbol ? e : _root(e.args[1])

# The # cannot appear in a name a user types.
_colparam(s::Symbol) = Symbol(s, "#col")
const _NPARAM = Symbol("#n")

_ispath(e) = e isa Symbol || (e isa Expr && e.head === :. && length(e.args) == 2 &&
    e.args[2] isa QuoteNode && _ispath(e.args[1]))

function _bindnames(p)::Vector{Symbol}
    p isa Symbol && return [p]
    p isa Expr || return Symbol[]
    p.head in (:tuple, :parameters) &&
        return reduce(vcat, map(_bindnames, p.args); init = Symbol[])
    p.head in (:(::), :kw, :(=), :...) && return _bindnames(p.args[1])
    Symbol[]
end

_dotted(f, args...) = Expr(:., f, Expr(:tuple, args...))

_isbool(x) = x isa Union{Bool,Missing}

_notbool(op::Symbol, x) = _argerror(op, "a condition must be Bool or missing",
    Text("$(repr(x)) of type $(typeof(x))"), "Use a Bool condition such as x .> 0.")

# The operators && || ! of a macro, one value per row.
_and(a::Union{Bool,Missing}, b::Union{Bool,Missing}) = a & b
_and(a, b) = _notbool(:&&, _isbool(a) ? b : a)
_or(a::Union{Bool,Missing}, b::Union{Bool,Missing}) = a | b
_or(a, b) = _notbool(:||, _isbool(a) ? b : a)
_not(a::Union{Bool,Missing}) = !a
_not(f::Function) = !f
_not(a) = _notbool(:!, a)

# A short-form definition in an expression is not supported.
function _isdef(l)
    Meta.isexpr(l, :where) && (l = l.args[1])
    Meta.isexpr(l, :(::), 2) && (l = l.args[1])
    Meta.isexpr(l, :call)
end

function _nodef(x, ctx::_Ctx)
    _isdef(x.args[1]) || return
    _argerror(ctx.verb, "a function definition is not supported in an expression",
        Text(string(x.args[1])), _STMTFIX)
end

const _STMTFIX = "Use a comprehension or a function, or compute the value " *
    "before the macro and write \$name."

# A local that may share memory with a column.
_marker(s::Symbol) = Symbol("#loc#", s)

# Calls known to make a new array; others may return it.
const _FRESH = (:copy, :deepcopy, :similar, :zeros, :ones, :fill, :collect, :falses,
    :trues, :Vector, :Array, :Dict, :Set, :sort, :map, :filter, :reverse, :unique, :vcat,
    :hcat, :cat)
const _NEWARRAY = (:vect, :comprehension, :typed_comprehension, :vcat, :hcat, :hvcat,
    :ncat, :typed_vcat, :typed_hcat, :typed_hvcat, :typed_ncat)

function _isbang(n::Symbol)
    s = String(n)
    length(s) > 1 && endswith(s, "!") && !Base.isoperator(n)
end

_lastname(f) = f isa Symbol ? f : f.args[2].value

# A right side known to be a new array: its name is safe.
function _isfresh(r)
    r isa Expr || return false
    r.head in _NEWARRAY && return true
    r.head === :ref && length(r.args) == 1 && return true
    r.head === :. && length(r.args) == 2 && Meta.isexpr(r.args[2], :tuple) && return true
    r.head === :call || return false
    f = r.args[1]
    f === :|> && length(r.args) == 3 && return _isfresh(Expr(:call, r.args[3], r.args[2]))
    Meta.isexpr(f, :curly) && return f.args[1] isa Symbol && f.args[1] in _FRESH
    f isa Symbol && (haskey(_DOT, f) || startswith(string(f), ".")) && return true
    _ispath(f) && _lastname(f) in _FRESH
end

function _bindlocal!(b::Set{Symbol}, p, rhs, ctx::_Ctx)
    for n in _bindnames(p)
        push!(b, n)
        if _isfresh(rhs)
            delete!(b, _marker(n))
        else
            push!(b, _marker(n))
            p isa Symbol ? (ctx.locals[n] = rhs) : delete!(ctx.locals, n)
        end
    end
end

# The name a target starts with; any other form is itself.
function _mroot(t)
    t isa Symbol && return t
    t isa QuoteNode && return t.value isa Symbol ? t : nothing
    t isa Expr || return nothing
    (t.head === :$ || _isfresh(t)) && return nothing
    t.head === :ref && return _mroot(t.args[1])
    t.head === :. && length(t.args) == 2 && t.args[2] isa QuoteNode &&
        return _mroot(t.args[1])
    t
end

_show(x) = replace(replace(string(x), r"#= .*? =#\s*" => ""), r"\s+" => " ")

# What the user wrote; an assignment from its parts.
const _WRAPLHS = (:(::), :block, :let, :if, :macrocall)

function _gottext(e::Expr)
    s = _show(e)
    e.head === :call && return s
    wrap = Meta.isexpr(e.args[1], _WRAPLHS)
    occursin("\$(Expr(", s) || wrap || return s
    l = wrap ? "(" * _show(e.args[1]) * ")" : _show(e.args[1])
    "$l $(e.head) $(_show(e.args[2]))"
end

_bindhint(r, ctx::_Ctx) = (rhs = get(ctx.locals, r, nothing);
    rhs === nothing ? "bind $r to a copy where it is set" :
    "bind $r to a copy where it is set: $r = copy($rhs)")

# The fix for one form: :rebind, :atdot, :copy or :bang.
function _mutfix(kind::Symbol, info, r, loc::Bool, ctx::_Ctx)
    kind === :rebind && return info
    r isa Expr && return "The target may share memory with an input column. " *
        "Copy first: write t = copy($(_show(r))), then change t."
    kind === :atdot && return "Inside @. an assignment is .=, which changes $r in " *
        "place. Write the value without an assignment."
    if kind === :copy
        return loc ? uppercasefirst(_bindhint(r, ctx)) * "." :
            "Copy first: write t = copy($r), then change t."
    end
    n, f, dot = info
    pre = "Use the form without ! ($(n[1:end-1]) for $n), or "
    loc ? pre * _bindhint(r, ctx) * "." :
        pre * "copy first: t = copy($r), then $f$(dot ? "." : "")(t)."
end

# A change in place of a free or shared name is refused.
function _nomut(root, e, kind::Symbol, info, bound::Set{Symbol}, ctx::_Ctx)
    root === nothing && return
    forced, loc = root isa QuoteNode || root isa Expr, false
    if !forced
        if root in bound
            _marker(root) in bound || return
            loc = true
        else
            root in _RESERVED && return
        end
    end
    fix = _mutfix(kind, info, root, loc, ctx)
    forced || loc || (fix *= " If $root is a variable you mean to change, write \$$root.")
    _argerror(ctx.verb, "an expression must not change a name in place",
        Text(_gottext(e)), fix)
end

function _checkassign(e::Expr, bound::Set{Symbol}, ctx::_Ctx)
    h, l = e.head, e.args[1]
    dotted = startswith(string(h), ".")
    for t in (Meta.isexpr(l, :tuple) ? l.args : Any[l])
        (t isa Symbol && !dotted && !ctx.notrap) && continue
        if t isa Symbol
            rhs = e.args[2]
            fix = h === :.= ? "Write $t = $rhs to bind a new value." : "Write " *
                string(Expr(:(=), t, Expr(:call, Symbol(chop(string(h))), t, rhs))) * "."
            kind = dotted ? :rebind : :atdot
            _nomut(t, e, kind, fix, bound, ctx)
        else
            _nomut(_mroot(t), e, :copy, nothing, bound, ctx)
        end
    end
end

_isfunlit(a) = Meta.isexpr(a, :->) ||
    (Meta.isexpr(a, :function) && Meta.isexpr(a.args[1], :tuple))

# Which positional argument a !-function changes.
function _mutarg(n::Symbol, pos)
    n in (:filter!, :map!, :broadcast!, :accumulate!, :mergewith!, :unique!) && return 2
    n in (:sum!, :prod!, :maximum!, :minimum!, :any!, :all!) && length(pos) >= 3 && return 2
    _isfunlit(pos[1]) && return 2
    n === :replace! && length(pos) >= 2 &&
        !(Meta.isexpr(pos[2], :call) && pos[2].args[1] === :(=>)) && return 2
    1
end

# A call of f! on a name changes it in place.
function _checkbang(f, args, e::Expr, bound::Set{Symbol}, ctx::_Ctx;
                    dot::Bool = false, plain::Bool = false)
    if f in (:|>, :.|>) && length(args) == 2 && _ispath(args[2]) &&
       !(_root(args[2]) in bound) && _isbang(_lastname(args[2]))
        return _nomut(_mroot(args[1]), e, :bang,
            (String(_lastname(args[2])), args[2], f === :.|>), bound, ctx)
    end
    _ispath(f) && !(_root(f) in bound) && _isbang(_lastname(f)) || return
    pos = filter(!_iskw, args)
    isempty(pos) && return
    n = _lastname(f)
    i = _mutarg(n, pos)
    plain && i == 2 && (i = 1)
    i <= length(pos) || return
    _nomut(_mroot(pos[i]), e, :bang, (String(n), f, dot), bound, ctx)
end

function _rw(e, bound::Set{Symbol}, ctx::_Ctx)
    e isa Symbol && return _rwsym(e, bound, ctx)
    if e isa QuoteNode
        e.value isa Symbol || return e
        e.value in ctx.forced || push!(ctx.forced, e.value)
        return _colparam(e.value)
    end
    e isa Expr || return e
    h, a = e.head, e.args
    rw(x) = _rw(x, bound, ctx)
    h !== :(=) && endswith(string(h), "=") && _checkassign(e, bound, ctx)
    h === :(=) && !(a[1] isa Symbol && !ctx.notrap) &&
        !_isdef(a[1]) && _checkassign(e, bound, ctx)
    if h === :$
        push!(ctx.holes, a[1])
        v = Symbol("#v", length(ctx.holes))
        return ctx.notrap ? Expr(:$, v) : v
    end
    h === :quote && return e
    h === :call && return _rwcall(e, bound, ctx)
    h === :. && return _rwdot(e, bound, ctx)
    h === :comparison && return _rwchain(e, bound, ctx)
    if ctx.depth == 0
        if h === :&& || h === :|| || ((h === :if || h === :elseif) && length(a) == 3)
            out = h === :&& ? _dotted(GlobalRef(TableOps, :_and), rw(a[1]), rw(a[2])) :
                h === :|| ? _dotted(GlobalRef(TableOps, :_or), rw(a[1]), rw(a[2])) :
                _dotted(GlobalRef(Base, :ifelse), map(rw, a)...)
            _nobranch(e, ctx)
            return out
        end
        (h === :if || h === :elseif) && length(a) == 2 && _argerror(ctx.verb,
            "an if without an else is not supported in an expression", Text("if"),
            "Write c ? a : b, with a value for both cases.")
        h === :string && return _dotted(GlobalRef(Base, :string), map(rw, a)...)
    end
    h === :-> && return _rwlambda(e, bound, ctx)
    h === :function && length(a) == 2 && Meta.isexpr(a[1], :tuple) &&
        return _rwlambda(e, bound, ctx)
    h === :do && length(a) == 2 && Meta.isexpr(a[1], :call) &&
        return Expr(:do, _rwcall(a[1], bound, ctx; plain = true), rw(a[2]))
    ctx.depth == 0 && !ctx.notrap && haskey(_COMPOUND, h) && a[1] isa Symbol &&
        return Expr(:(=), a[1], rw(Expr(:call, _COMPOUND[h], a[1], a[2])))
    h === :let && return _rwlet(e, bound, ctx)
    h === :block && return _rwblock(e, bound, ctx)
    h === :generator && return _rwgen(e, bound, ctx)
    h === :macrocall && return _rwmacro(e, bound, ctx)
    h === :curly && return e
    h === :kw && return Expr(:kw, a[1], rw(a[2]))
    if h === :(=)
        _nodef(e, ctx)
        _noteassign!(ctx, a[1], bound)
        return Expr(:(=), a[1] isa Symbol ? a[1] : rw(a[1]), rw(a[2]))
    end
    h in (:for, :while, :function, :macro, :struct, :module, :toplevel) &&
        _argerror(ctx.verb, "a $h statement is not supported in an expression",
            Text(string(h)), _STMTFIX)
    Expr(h, map(rw, a)...)
end

const _DOTMACROS = (Symbol("@."), Symbol("@__dot__"))

# Inside @. the user dots the calls, so nothing is checked.
function _rwmacro(e::Expr, bound::Set{Symbol}, ctx::_Ctx)
    a = e.args
    m = a[1]
    Meta.isexpr(m, :., 2) && m.args[1] === :Base && (m = m.args[2])
    m isa QuoteNode && (m = m.value)
    old = ctx.notrap
    m in _DOTMACROS && (ctx.notrap = true)
    out = Expr(:macrocall, a[1], a[2], [_rw(x, bound, ctx) for x in a[3:end]]...)
    ctx.notrap = old
    out
end

function _rwsym(s::Symbol, bound::Set{Symbol}, ctx::_Ctx)
    (s in bound || s in _RESERVED) && return s
    s in ctx.names || push!(ctx.names, s)
    s
end

# The verb a macro name stands for: @where is where.
_rtverb(v::Symbol) = (s = String(v); startswith(s, "@") ? Symbol(s[2:end]) : v)

# The Base function a call head names, or nothing.
function _headname(f, bound::Set{Symbol})
    f isa Symbol && return f in bound ? nothing : f
    Meta.isexpr(f, :., 2) && f.args[1] in (:Base, :Core) && !(f.args[1] in bound) &&
        f.args[2] isa QuoteNode && f.args[2].value isa Symbol ? f.args[2].value : nothing
end

_iskw(a) = a isa Expr && a.head in (:parameters, :kw)

const _IDENT = (:(===), :(!==), :≡, :≢)

# An operand of a dotted test, in parentheses if needed.
const _LOWOPS = (:(==), :(!=), :≠, :<, :(<=), :≤, :>, :(>=), :≥, :≈, :≉, :&, :|, :⊻,
                 :in, :∈, :∉, :isa, :(===), :(!==), :≡, :≢)
_lit(x) = x isa Union{Expr,Symbol,QuoteNode} ? string(x) : repr(x)
_operand(x) = x isa Expr && (!(x.head in (:call, :ref, :., :vect, :tuple)) ||
    (x.head === :call && x.args[1] in _LOWOPS)) ? "($x)" : _lit(x)

# The identity operator a head names, with any module path.
function _identname(f, bound::Set{Symbol})
    if f isa Symbol
        return f in _IDENT && !(f in bound) ? f : nothing
    end
    _ispath(f) && !(_root(f) in bound) && _lastname(f) in _IDENT ? _lastname(f) : nothing
end

# An identity test of a column is one value; it is checked.
function _identtrap(name::Symbol, args, new::Function, ctx::_Ctx)
    name in _IDENT && length(args) == 2 || return nothing
    neg = name in (:(!==), :≢)
    fix = (neg ? ".!==" : ".===")
    fix = "$(_operand(args[1])) $fix $(_operand(args[2]))"
    for (x, y) in (args, reverse(args))
        (y in (:missing, :nothing) && !(x in (:missing, :nothing))) || continue
        fn = y === :missing ? :ismissing : :isnothing
        fix = (neg ? ".!" : "") * "$fn.($(_lit(x)))"
        break
    end
    Expr(:call, GlobalRef(TableOps, :_trapcall), QuoteNode(_rtverb(ctx.verb)),
         GlobalRef(Base, name), string(Expr(:call, name, args...)), fix, new()...)
end

# A call that tests one value is checked when it runs (D20).
function _trapexpr(e::Expr, bound::Set{Symbol}, ctx::_Ctx)
    f, args = e.args[1], e.args[2:end]
    if f === :|> && length(args) == 2 && _ispath(args[2]) && !(_root(args[2]) in bound)
        t = _trapexpr(Expr(:call, args[2], args[1]), bound, ctx)
        t === nothing || return t
    end
    op = _identname(f, bound)
    new() = [_rw(a, bound, ctx) for a in args]
    op === nothing || return _identtrap(op, args, new, ctx)
    name = _headname(f, bound)
    name === nothing && return nothing
    ref = GlobalRef(TableOps, :_trapcall)
    verb, text = QuoteNode(_rtverb(ctx.verb)), string(e)
    pos = filter(!_iskw, args)
    lo, hi = get(_WHOLE, name, (0, -1))
    if lo <= length(pos) <= hi
        _addcall!(ctx, f)
        kws = Any[x for a in args if _iskw(a)
                    for x in (a.head === :parameters ? a.args : [a])]
        call = Expr(:call, ref)
        isempty(kws) ||
            push!(call.args, Expr(:parameters, [_rw(x, bound, ctx) for x in kws]...))
        dargs = copy(args)
        if name in (:get, :haskey)
            i = findfirst(!_iskw, dargs)
            name === :get && Meta.isexpr(dargs[i], :->) &&
                (i = findnext(!_iskw, dargs, i + 1))
            dargs[i] = Expr(:call, :Ref, dargs[i])
        end
        fix = string(Expr(:., f, Expr(:tuple, dargs...)))
        push!(call.args, verb, f, text, fix, [_rw(a, bound, ctx) for a in pos]...)
        return call
    end
    nothing
end

_wholecol(verb::Symbol, got::String, fix::String) = _argerror(verb,
    "a test on a whole column gives one value, not one per row", Text(got),
    "Write $fix to test each value.")

# An array or skipmissing stands for a whole column.
_isbulk(a) = a isa AbstractArray || a isa Base.SkipMissing

_hasvec(f, args::Tuple) = any(_isbulk, args)
function _hasvec(::typeof(get), args::Tuple)
    k = !isempty(args) && args[1] isa Function ? 3 : 2
    length(args) >= k && _isbulk(args[k])
end
_hasvec(::typeof(haskey), args::Tuple) = length(args) > 1 && _isbulk(args[2])

# The call of f, refused when an argument is a vector.
function _trapcall(verb::Symbol, f, text::String, fix::String, args...; kw...)
    _hasvec(f, args) && _wholecol(verb, text, fix)
    f(args...; kw...)
end

# Base.:+ is the operator +.
function _baseop(f, bound::Set{Symbol})
    Meta.isexpr(f, :., 2) && f.args[1] === :Base && !(:Base in bound) &&
        f.args[2] isa QuoteNode || return f
    op = f.args[2].value
    haskey(_DOT, op) || op in (:in, :∈, :∉) ? op : f
end

# plain: the call heads a do block, so it stays as it is.
function _rwcall(e::Expr, bound::Set{Symbol}, ctx::_Ctx; plain::Bool = false)
    f, args = _baseop(e.args[1], bound), e.args[2:end]
    rw(x) = _rw(x, bound, ctx)
    _checkbang(f, args, e, bound, ctx; plain)
    if !plain && ctx.depth == 0 && !ctx.notrap
        t = _trapexpr(e, bound, ctx)
        t === nothing || return t
    end
    if f isa Symbol && !(f in bound)
        if ctx.depth == 0 && !plain
            f === :! && length(args) == 1 &&
                return _dotted(GlobalRef(TableOps, :_not), rw(args[1]))
            haskey(_DOT, f) && return Expr(:call, _DOT[f], map(rw, args)...)
            if (f === :in || f === :∈ || f === :∉) && length(args) == 2
                return _dotted(GlobalRef(Base, f === :∉ ? f : :in), rw(args[1]),
                    Expr(:call, GlobalRef(Base, :Ref), rw(args[2])))
            end
        end
        if f === :n && isempty(args)
            ctx.usesn = true
            return _NPARAM
        end
    end
    pipe = f in (:|>, :.|>) && length(args) == 2
    rargs() = [pipe && i == 2 ? _rwfn(x, bound, ctx) : rw(x)
               for (i, x) in enumerate(args)]
    if _ispath(f) && !(_root(f) in bound)
        (f isa Symbol && (Base.isoperator(f) || f === :in)) || _addcall!(ctx, f)
        return Expr(:call, f, rargs()...)
    end
    Expr(:call, _rwfn(f, bound, ctx), rargs()...)
end

# A $f ending in ! is checked once, when the spec is built.
function _rwfn(x, bound::Set{Symbol}, ctx::_Ctx)
    n = length(ctx.holes)
    r = _rw(x, bound, ctx)
    Meta.isexpr(x, :$) && push!(ctx.fnholes, n + 1)
    _ispath(x) && !(_root(x) in bound) && _addcall!(ctx, x)
    r
end

function _rwdot(e::Expr, bound::Set{Symbol}, ctx::_Ctx)
    a = e.args
    rw(x) = _rw(x, bound, ctx)
    if length(a) == 2 && a[2] isa Expr && a[2].head === :tuple
        f = a[1]
        _checkbang(f, a[2].args, e, bound, ctx; dot = true)
        if _ispath(f) && !(_root(f) in bound)
            (f isa Symbol && Base.isoperator(f)) || _addcall!(ctx, f)
        else
            f = _rwfn(f, bound, ctx)
        end
        return _dotted(f, map(rw, a[2].args)...)
    end
    _ispath(e) && !(_root(e) in bound) && _addcall!(ctx, e)
    Expr(:., rw(a[1]), a[2])
end

# One link of a chain, from its rewritten sides l and r.
function _rwlink(op::Symbol, l, r, ol, or, ctx::_Ctx)
    haskey(_DOT, op) && return Expr(:call, _DOT[op], l, r)
    op in (:in, :∈, :∉) && return _dotted(GlobalRef(Base, op === :∉ ? op : :in), l,
        Expr(:call, GlobalRef(Base, :Ref), r))
    if op === :isa && !ctx.notrap
        _addcall!(ctx, :isa)
        return Expr(:call, GlobalRef(TableOps, :_trapcall), QuoteNode(_rtverb(ctx.verb)),
                    :isa, string(Expr(:call, :isa, ol, or)), "isa.($ol, $or)", l, r)
    end
    t = ctx.notrap ? nothing : _identtrap(op, Any[ol, or], () -> Any[l, r], ctx)
    t === nothing ? Expr(:call, op, l, r) : t
end

# A middle term is bound once, so it is computed once.
function _rwchain(e::Expr, bound::Set{Symbol}, ctx::_Ctx)
    a = e.args
    terms = Any[_rw(x, bound, ctx) for x in a[1:2:end]]
    if ctx.depth > 0
        return Expr(:comparison,
            [isodd(i) ? terms[(i + 1) ÷ 2] : a[i] for i in eachindex(a)]...)
    end
    ops, orig = a[2:2:end], a[1:2:end]
    lets = Expr[]
    for i in 2:length(terms) - 1
        terms[i] isa Union{Symbol,Number} && continue
        g = Symbol("#c", i)
        push!(lets, Expr(:(=), g, terms[i]))
        terms[i] = g
    end
    parts = [_rwlink(ops[i], terms[i], terms[i + 1], orig[i], orig[i + 1], ctx)
             for i in eachindex(ops)]
    body = foldl((x, y) -> Expr(:call, :.&, x, y), parts)
    isempty(lets) ? body : Expr(:let, Expr(:block, lets...), body)
end

# Inside a lambda the operators are not dotted.
function _rwlambda(e::Expr, bound::Set{Symbol}, ctx::_Ctx)
    ctx.depth += 1
    body, mine = _scope(() -> _rw(e.args[2], union(bound, _bindnames(e.args[1])), ctx), ctx)
    ctx.depth -= 1
    Expr(e.head, e.args[1], _withlocals(body, _unread(mine, ctx)))
end

function _rwlet(e::Expr, bound::Set{Symbol}, ctx::_Ctx)
    bs = e.args[1]
    bs = bs isa Expr && bs.head === :block ? bs.args : [bs]
    b = copy(bound)
    out = Any[]
    for x in bs
        if x isa Expr && x.head === :(=)
            _nodef(x, ctx)
            push!(out, Expr(:(=), x.args[1], _rw(x.args[2], b, ctx)))
            _bindlocal!(b, x.args[1], x.args[2], ctx)
        else
            push!(out, x)
            union!(b, _bindnames(x))
        end
    end
    Expr(:let, Expr(:block, out...), _rw(e.args[2], b, ctx))
end

_isassign(x) = x isa Expr && x.head === :(=) &&
    (x.args[1] isa Symbol || Meta.isexpr(x.args[1], :tuple))

# A name declared local binds from there on.
function _rwlocal!(y, b::Set{Symbol}, ctx::_Ctx)
    _isassign(y) || (union!(b, _bindnames(y)); return y)
    out = Expr(:(=), y.args[1], _rw(y.args[2], b, ctx))
    _bindlocal!(b, y.args[1], y.args[2], ctx)
    out
end

# A name assigned in a block is local to it from there on.
function _rwblock(e::Expr, bound::Set{Symbol}, ctx::_Ctx)
    b = copy(bound)
    out = Any[]
    for x in e.args
        if _isassign(x)
            _checkassign(x, b, ctx)
            push!(out, Expr(:(=), x.args[1], _rw(x.args[2], b, ctx)))
            _noteassign!(ctx, x.args[1], b)
            _bindlocal!(b, x.args[1], x.args[2], ctx)
        elseif Meta.isexpr(x, :local)
            push!(out, Expr(:local, [_rwlocal!(y, b, ctx) for y in x.args]...))
        else
            push!(out, _rw(x, b, ctx))
        end
    end
    Expr(:block, out...)
end

function _rwiter!(s, b::Set{Symbol}, ctx::_Ctx)
    if Meta.isexpr(s, :filter)
        its = Any[_rwiter!(x, b, ctx) for x in s.args[2:end]]
        return Expr(:filter, _rw(s.args[1], b, ctx), its...)
    end
    Meta.isexpr(s, :(=)) || return _rw(s, b, ctx)
    it = _rw(s.args[2], b, ctx)
    union!(b, _bindnames(s.args[1]))
    Expr(:(=), s.args[1], it)
end

function _rwgen(e::Expr, bound::Set{Symbol}, ctx::_Ctx)
    ctx.depth += 1
    b = copy(bound)
    specs = Any[_rwiter!(s, b, ctx) for s in e.args[2:end]]
    body, mine = _scope(() -> _rw(e.args[1], b, ctx), ctx)
    ctx.depth -= 1
    Expr(:generator, _withlocals(body, _unread(mine, ctx)), specs...)
end

# The value of a bare name that is not a variable.
struct _Undef end
const _UNDEF = _Undef()

# A bare name in a pick position, decided per table.
# Abstract fields: 0.23 s a call site, not 0.42 s.
struct _NameRef
    name::Symbol
    val::Any
end

# A pick built from other picks once the table is known.
# Abstract fields: 0.23 s a call site, not 0.42 s.
struct _Later
    f::Any
    args::Tuple
end

# Marks a column in the values a spec closes over.
struct _Col end

# A spec of bare names, decided once the table is known.
# Abstract fields: 0.23 s a call site, not 0.42 s.
struct _MSpec
    kind::Symbol
    names::Vector{Symbol}
    forced::Vector{Bool}
    vals::Tuple
    lam::Function
    wantn::Bool
    fast::Any
    calls::Tuple
end

_MSpec(kind::Symbol, names::Tuple, forced::Tuple, vals::Tuple, lam, wantn::Bool, fast,
       calls::Tuple) = _MSpec(kind, collect(Symbol, names),
    collect(Bool, forced), vals, lam, wantn, fast, calls)

# The function of a spec; columns fill the _Col places.
struct _MacroFn{W,L,V<:Tuple,C<:Tuple} <: Function
    lam::L
    vals::V
    calls::C
end
_MacroFn{W}(lam::L, vals::V, calls::C) where {W,L,V<:Tuple,C<:Tuple} =
    _MacroFn{W,L,V,C}(lam, vals, calls)

_fill(::Tuple{}, ::Tuple) = ()
_fill(v::Tuple{_Col,Vararg{Any}}, c::Tuple) = (c[1], _fill(Base.tail(v), Base.tail(c))...)
_fill(v::Tuple, c::Tuple) = (v[1], _fill(Base.tail(v), c)...)

(f::_MacroFn{false})(cols::AbstractVector...) = f.lam(_fill(f.vals, cols)...)
(f::_MacroFn{true})(cols::AbstractVector...) =
    f.lam(length(cols[1]), _fill(f.vals, cols)...)

# The function of n() in a spec without columns.
struct _NFn{L,V<:Tuple,C<:Tuple} <: Function
    lam::L
    vals::V
    calls::C
end
(f::_NFn)(n::Int) = f.lam(n, f.vals...)

# The functions an expression calls, for ColSpec.calls.
_calls(f::_MacroFn) = f.calls
_calls(f::_NFn) = f.calls

_hascol(t::Table, n::Symbol) = haskey(getfield(t, :lookup), n)
_hascol(t::GroupedTable, n::Symbol) = _hascol(getfield(t, :parent), n)
_hascol(p::PanelTable, n::Symbol) = _hascol(getfield(p, :table), n)

# A function in a pick position is read as a missing column.
function _unknown(verb::Symbol, name::Symbol, t, isfun::Bool = false)
    nms = names(t)
    near = _suggest(name, nms)
    hint = near === nothing ? _available(nms) : "Did you mean $(repr(near))?"
    isfun ? _argerror(verb, "a name is not a column", name,
        "$hint To use the function as a predicate, write \$$name.") :
        _argerror(verb, "a name is neither a column nor a variable", name,
            "$hint To use a variable, define it before this call.")
end

# new: the columns that earlier mutate specs made.
_deref(x, t, verb::Symbol, new::Vector{Symbol}) = x
function _deref(r::_NameRef, t, verb::Symbol, new::Vector{Symbol})
    (r.name in new || _hascol(t, r.name)) && return r.name
    r.val === _UNDEF && _unknown(verb, r.name, t)
    r.val isa Function && _unknown(verb, r.name, t, true)
    r.val
end
_deref(l::_Later, t, verb::Symbol, new::Vector{Symbol}) =
    l.f(map(a -> _deref(a, t, verb, new), l.args)...)

function _deref(m::_MSpec, t, verb::Symbol, new::Vector{Symbol})
    k = length(m.names)
    iscol = falses(k)
    for i in 1:k
        n = m.names[i]
        if n in new || _hascol(t, n)
            iscol[i] = true
        elseif m.forced[i]
            _notfound(verb, n, names(t))
        elseif m.vals[i] === _UNDEF
            _unknown(verb, n, t)
        end
    end
    m.kind === :n && return _RowsFn(identity)
    cols = m.names[iscol]
    if k == 1 && length(cols) == 1
        m.kind === :name && return cols[1]
        m.kind === :call1 && m.fast isa Function &&
            return cols[1] => _having(verb, m.fast)
    end
    if isempty(cols)
        m.wantn && return _RowsFn(_NFn(m.lam, m.vals, _withfns(m, iscol)))
        v = m.lam(m.vals...)
        return verb === :where && !(v isa Function) ? Returns(v) : v
    end
    vals = Tuple(iscol[i] ? _Col() : m.vals[i] for i in 1:k)
    cols => _having(verb, _MacroFn{m.wantn}(m.lam, vals, _withfns(m, iscol)))
end

# A function held in a variable may be a window helper.
_withfns(m::_MSpec, iscol::BitVector) =
    (m.calls..., Tuple(v for (i, v) in enumerate(m.vals) if !iscol[i] && v isa Function)...)

# A column condition of @where may give one value per group.
_having(verb::Symbol, f) = verb === :where && f isa Function ? _GroupCond(f) : f
_calls(c::_GroupCond) = _calls(c.f)

_ref(name::Symbol) = GlobalRef(TableOps, name)

# The variable's value, or _UNDEF when it is not defined.
_valueof(s::Symbol) = Expr(:if, Expr(:isdefined, s), s, _ref(:_UNDEF))

_atom(e) = e isa Symbol ? !(e in _RESERVED) : e isa QuoteNode && e.value isa Symbol

_macroname(verb::Symbol) = Symbol("@", verb)

# The kind of a spec decides what _deref may turn it into.
function _kind(e)
    e == Expr(:call, :n) && return :n
    _atom(e) && return :name
    if Meta.isexpr(e, :call, 2) && _ispath(e.args[1]) && _atom(e.args[2])
        f = e.args[1]
        h = _headname(f, Set{Symbol}())
        (h in (:in, :∈) || haskey(_DOT, h) || haskey(_WHOLE, h)) || return :call1
    end
    :general
end

# The call heads that exist in the user's scope, as a tuple; the
# values of the holes are calls too.
function _callsexpr(calls, holes::Vector{Symbol} = Symbol[])
    vals = Any[c isa Symbol ? _valueof(c) :
        Expr(:if, Expr(:isdefined, _root(c)),
             Expr(:try, Expr(:block, c), Symbol("#e"), Expr(:block, _ref(:_UNDEF))),
             _ref(:_UNDEF)) for c in calls]
    Expr(:call, _ref(:_known), Expr(:tuple, vals..., holes...))
end

_known(t::Tuple) = filter(x -> !(x isa _Undef), t)

# Code that builds one spec; it runs in the user's scope.
function _specexpr(verb::Symbol, e)
    verb === :where && e isa Bool && return Expr(:call, GlobalRef(Base, :Returns), e)
    (e isa Expr || e isa Symbol || e isa QuoteNode) || return e
    _acrosscall(e) && return _acrossexpr(verb, e)
    Meta.isexpr(e, :->) && return e
    Meta.isexpr(e, :call, 3) && e.args[1] === :(=>) &&
        return _later(GlobalRef(Base, :Pair), _pickexpr(verb, e.args[2]), e.args[3])
    ctx = _Ctx(_macroname(verb))
    _rw(e, Set{Symbol}(), ctx)
    names0 = ctx.names
    ctx = _Ctx(_macroname(verb))
    ctx.known = names0
    body = _rw(e, Set{Symbol}(), ctx)
    kind = _kind(e)
    names = vcat(ctx.names, ctx.forced)
    params = vcat(ctx.names, [_colparam(s) for s in ctx.forced])
    body = _withlocals(body, _unread(ctx.assigned, ctx))
    ctx.usesn && pushfirst!(params, _NPARAM)
    vals = Expr(:tuple, [_valueof(s) for s in ctx.names]...,
                fill(nothing, length(ctx.forced))...)
    forced = Expr(:tuple, fill(false, length(ctx.names))...,
                  fill(true, length(ctx.forced))...)
    mk = Expr(:call, _ref(:_MSpec), QuoteNode(kind), Expr(:tuple, QuoteNode.(names)...),
        forced, vals, Expr(:->, Expr(:tuple, params...), body), ctx.usesn,
        kind === :call1 ? e.args[1] : nothing,
        _callsexpr(ctx.calls, [Symbol("#v", i) for i in eachindex(ctx.holes)]))
    isempty(ctx.holes) && return mk
    hs = [i in ctx.fnholes ? Expr(:call, _ref(:_nobangval), QuoteNode(ctx.verb), h) : h
          for (i, h) in enumerate(ctx.holes)]
    Expr(:let, Expr(:block, [Expr(:(=), Symbol("#v", i), h)
                             for (i, h) in enumerate(hs)]...), mk)
end

_later(f, args...) = Expr(:call, _ref(:_Later), f, Expr(:tuple, args...))

# Code that builds one pick.
function _pickexpr(verb::Symbol, e)
    if e isa Symbol
        e in _RESERVED && return e
        return Expr(:call, _ref(:_NameRef), QuoteNode(e), _valueof(e))
    end
    e isa Expr || return e
    e.head === :$ && return e.args[1]
    e.head === :vect &&
        return _later(GlobalRef(Base, :vect), (_pickexpr(verb, x) for x in e.args)...)
    e.head === :call || return e
    f, a = e.args[1], e.args[2:end]
    f === :(:) && _argerror(_macroname(verb), "a range of columns is not supported",
        Text(string(e)), "Name the columns, or use a picker such as " *
        "startswith(\"a\") or of_type(Int).")
    f === :- && length(a) == 1 && return _later(_ref(:except), _pickexpr(verb, a[1]))
    f === :except && return _later(_ref(:except), (_pickexpr(verb, x) for x in a)...)
    if f === :desc && length(a) == 1
        (_atom(a[1]) || a[1] isa String || Meta.isexpr(a[1], :$)) || _argerror(
            _macroname(verb), "desc takes a column name", Text(string(e)),
            "Compute the key with mutate first, then sort by its name.")
        return _later(_ref(:desc), _pickexpr(verb, a[1]))
    end
    e
end

# What each macro's positional and keyword arguments are.
const _MODES = Dict{Symbol,Tuple{Symbol,Symbol}}(
    :select => (:pick, :pick), :rename => (:pick, :pick), :relocate => (:pick, :pick),
    :pull => (:pick, :value), :mutate => (:spec, :spec), :summarize => (:spec, :spec),
    :where => (:spec, :spec), :arrange => (:pick, :value), :distinct => (:pick, :value),
    :slice => (:value, :value), :slice_head => (:value, :value),
    :slice_tail => (:value, :value), :slice_min => (:pick, :value),
    :slice_max => (:pick, :value), :slice_sample => (:value, :value),
    :group_by => (:pick, :value), :ungroup => (:value, :value), :tally => (:pick, :value),
    :fill_gaps => (:value, :value), :inner_join => (:value, :value),
    :left_join => (:value, :value), :right_join => (:value, :value),
    :full_join => (:value, :value), :semi_join => (:value, :value),
    :anti_join => (:value, :value), :cross_join => (:value, :value),
    :bind_rows => (:value, :value), :bind_cols => (:value, :value))

function _split(verb::Symbol, args)
    m = _macroname(verb)
    pos, kws = Any[], Pair{Symbol,Any}[]
    function addkw(x)
        if x isa Symbol
            push!(kws, x => x)
        elseif Meta.isexpr(x, :kw) || Meta.isexpr(x, :(=))
            x.args[1] isa Symbol || _argerror(m, "the left side of = must be a plain name",
                Text(string(x.args[1])), "Write name = value, or var\"my name\" = value.")
            push!(kws, x.args[1] => x.args[2])
        else
            _argerror(m, "a keyword must be written name = value", Text(string(x)),
                "Write name = value.")
        end
    end
    for x in args
        Meta.isexpr(x, :parameters) && continue
        (Meta.isexpr(x, :kw) || Meta.isexpr(x, :(=))) ? addkw(x) : push!(pos, x)
    end
    for x in args
        Meta.isexpr(x, :parameters) && foreach(addkw, x.args)
    end
    seen = Set{Symbol}()
    for (k, _) in kws
        k in seen && _argerror(m, "a name is given twice", k,
            "Give each result its own name.")
        push!(seen, k)
    end
    pos, kws
end

_recipe(mode::Symbol, verb::Symbol, x) =
    mode === :pick ? _pickexpr(verb, x) : mode === :spec ? _specexpr(verb, x) : x

# Positional arguments the pipe form of a verb takes.
const _PIPEARITY = Dict(:slice => 1, :slice_min => 1, :slice_max => 1, :pull => 1,
    :slice_head => 0, :slice_tail => 0, :slice_sample => 0, :ungroup => 0,
    :fill_gaps => 0, :inner_join => 1, :left_join => 1, :right_join => 1,
    :full_join => 1, :semi_join => 1, :anti_join => 1, :cross_join => 1,
    :bind_rows => 1, :bind_cols => 1)

# Slice rows are plain Julia, so n() has no meaning.
function _nofn(e)
    e isa Expr || return
    e == Expr(:call, :n) && _argerror(_macroname(:slice),
        "n() is not available in the rows", Text("n()"),
        "Use slice_tail(t; n = 1) for the last row, or " *
        "slice_head(t; n = k) for the first k rows.")
    foreach(_nofn, e.args)
end

# A summarize spec may not read an earlier one.
function _noearlier(verb::Symbol, kws)
    for (i, (_, e)) in enumerate(kws)
        (e isa Expr || e isa Symbol) && !Meta.isexpr(e, :->) || continue
        Meta.isexpr(e, :call, 3) && e.args[1] === :(=>) && continue
        ctx = _Ctx(_macroname(verb))
        _rw(e, Set{Symbol}(), ctx)
        for n in ctx.names, j in 1:i-1
            n === kws[j].first && _argerror(_macroname(verb),
                "a specification reads an earlier specification", Text(string(n)),
                "Specifications are independent, so a bare name cannot read that " *
                "result. Write :$n for the column $n, \$$n for the variable $n, " *
                "or compute it again.")
        end
    end
end

# A call of a function that returns a table.
const _TABLEFNS = Set{Symbol}([setdiff(keys(_MODES), [:pull])...,
                               :summarise, :Table, :as_table, :PanelTable])

# The function name of a call, also as TableOps.name.
function _calledname(e)
    Meta.isexpr(e, :call) || return nothing
    f = e.args[1]
    Meta.isexpr(f, :., 2) && f.args[1] === :TableOps && f.args[2] isa QuoteNode &&
        (f = f.args[2].value)
    f isa Symbol ? f : nothing
end

function _tablecall(e)
    _calledname(e) in _TABLEFNS && return true
    Meta.isexpr(e, :call, 3) && e.args[1] === :|> || return false
    r = e.args[3]
    r isa Symbol ? r in _TABLEFNS :
        Meta.isexpr(r, :macrocall) || _calledname(r) in _TABLEFNS
end
_acrosscall(e) = _calledname(e) === :across

_acrossm(cols, fns, names) = across(cols, fns; names)

# Else a bare name would silently read a variable.
_sumbase(t::Table) = t
_sumbase(gt::GroupedTable) = _sumbase(getfield(gt, :parent))
_sumbase(p::PanelTable) = getfield(p, :table)

# What summarize groups by; a panel adds its time column.
_sumskip(t::Table) = Symbol[]
_sumskip(gt::GroupedTable{Table}) = getfield(gt, :keys)
_sumskip(p::PanelTable) = Symbol[getfield(p, :time)]
_sumskip(gp::GroupedTable{PanelTable}) =
    unique(vcat(getfield(gp, :keys), getfield(getfield(gp, :parent), :time)))

function _noacrossvar(args::Tuple, kwv::Tuple, t::AbstractTable)
    base, skip = _sumbase(t), _sumskip(t)
    made = Set{Symbol}()
    for a in args
        a isa Across && union!(made, (s.name for s in _across(a, base, :summarize, skip)))
    end
    isempty(made) || foreach(r -> _clash(r, t, made), kwv)
end

_clash(r, t, made::Set{Symbol}) = nothing
_clash(l::_Later, t, made::Set{Symbol}) = foreach(a -> _clash(a, t, made), l.args)
_clash(r::_NameRef, t, made::Set{Symbol}) = _clash1(r.name, r.val, false, t, made)
_clash(m::_MSpec, t, made::Set{Symbol}) =
    foreach((n, v, f) -> _clash1(n, v, f, t, made), m.names, m.vals, m.forced)

function _clash1(n::Symbol, val, forced::Bool, t, made::Set{Symbol})
    (forced || !(n in made) || val === _UNDEF || _hascol(t, n)) && return
    _argerror(_macroname(:summarize), "a specification reads a name that across makes",
        Text(string(n)), "Specifications are independent, so a bare name cannot " *
        "read what across makes. Write \$$n for the variable $n, or compute the " *
        "value again.")
end

# cols is a pick; the rest is plain Julia.
function _acrossexpr(verb::Symbol, e::Expr)
    m = _macroname(verb)
    pos, kws = _split(verb, e.args[2:end])
    length(pos) == 2 || _argerror(m, "across takes the columns and the functions",
        Text(string(e)),
        "Write across(cols, fns) or across(cols, fns; names = \"{col}_{fn}\").")
    for (k, _) in kws
        k === :names || _argerror(m, "across has no keyword $k", Text(string(e)),
            "The only keyword is names, for example names = \"{col}_{fn}\".")
    end
    names = isempty(kws) ? "{col}_{fn}" : kws[1].second
    plain(x) = Meta.isexpr(x, :$) ? x.args[1] : x
    _later(_ref(:_acrossm), _pickexpr(verb, pos[1]), plain(pos[2]), plain(names))
end

# Across runs first, so it cannot follow a named spec.
function _acrossorder(verb::Symbol, args)
    named = false
    for x in args
        Meta.isexpr(x, :parameters) && continue
        if Meta.isexpr(x, :kw) || Meta.isexpr(x, :(=))
            named = true
        elseif named && _acrosscall(x)
            _argerror(_macroname(verb), "across must come before the named " *
                "specifications", Text(string(x)), verb === :mutate ?
                "Move it first; it picks columns before they run. " *
                "To pick the columns they make, call @$verb again." :
                "Move it first, so that the results keep the written order.")
        end
    end
end

function _expand(verb::Symbol, args)
    pmode, kmode = _MODES[verb]
    pos, kws = _split(verb, args)
    named = pmode === :spec && verb !== :where
    verb === :slice && foreach(_nofn, pos)
    verb === :where && any(_acrosscall, pos) && _argerror(_macroname(verb),
        "across is not available in a condition", Text("across(…)"),
        "Write the conditions on the columns yourself.")
    verb in (:mutate, :summarize) && _acrossorder(verb, args)
    given = !isempty(pos) && !(pos[1] isa Symbol) && (Meta.isexpr(pos[1], :macrocall) ||
        named && !_acrosscall(pos[1]) ||
        length(pos) > get(_PIPEARITY, verb, typemax(Int)) ||
        verb === :where && _tablecall(pos[1]))
    tbl = given ? popfirst!(pos) : nothing
    if named
        for (i, x) in enumerate(pos)
            _acrosscall(x) || (i == 1 && x isa Symbol && !given) || _argerror(
                _macroname(verb),
                "a specification needs a name", Text(string(x)),
                "Write name = $x. If it is the table, pipe it: " *
                "$x |> @$verb(name = ...).")
        end
    end
    verb === :summarize && _noearlier(verb, kws)
    p = Expr(:tuple, (_recipe(pmode, verb, x) for x in pos)...)
    kn = Expr(:tuple, (QuoteNode(k) for (k, _) in kws)...)
    kv = Expr(:tuple, (_recipe(kmode, verb, v) for (_, v) in kws)...)
    given && return esc(Expr(:call, _ref(:_mtable), _ref(verb), tbl, p, kn, kv))
    cand = !isempty(pos) && pos[1] isa Symbol && !(pos[1] in _RESERVED) ?
        _valueof(pos[1]) : _ref(:_UNDEF)
    esc(Expr(:call, _ref(:_mrun), _ref(verb), cand, p, kn, kv))
end

_mtable(f, x, pos::Tuple, kwn::Tuple, kwv::Tuple) =
    _mapply(f, _table(x, nameof(f)), pos, kwn, kwv)

# A table first, or else a function of a table.
function _mrun(f, cand, pos::Tuple, kwn::Tuple, kwv::Tuple)
    verb = nameof(f)
    if cand !== _UNDEF && _istable(cand)
        return _mapply(f, _table(cand, verb), Base.tail(pos), kwn, kwv)
    end
    if !isempty(pos) && !(pos[1] isa Union{_NameRef,_Later,_MSpec}) && _istable(pos[1])
        return _mapply(f, _table(pos[1], verb), Base.tail(pos), kwn, kwv)
    end
    if verb === :where && !isempty(pos) && pos[1] isa _MSpec && _nocols(pos[1])
        v = pos[1].lam(pos[1].vals...)
        _istable(v) && return _mapply(f, _table(v, verb), Base.tail(pos), kwn, kwv)
        pos = (v isa Function ? v : Returns(v), Base.tail(pos)...)
    end
    _plain(pos) && _plain(kwv) && return f(pos...; NamedTuple{kwn}(kwv)...)
    t -> _mapply(f, _table(t, verb), pos, kwn, kwv)
end

# A spec that names no column and has no n().
_nocols(m::_MSpec) = isempty(m.names) && !m.wantn && m.kind !== :n

# No column reference in it: the function form's own pipe.
_plain(rs::Tuple) = !any(r -> r isa Union{_NameRef,_Later,_MSpec}, rs)

function _mapply(f, t, pos::Tuple, kwn::Tuple, kwv::Tuple)
    verb = nameof(f)
    new = Symbol[]
    if verb === :mutate && !isempty(pos)
        for r in pos
            t = f(t, _deref(r, t, verb, new))
        end
        isempty(kwn) && return t
        pos = ()
    end
    args = map(r -> _deref(r, t, verb, new), pos)
    verb === :summarize && _noacrossvar(args, kwv, t)
    vals = Any[]
    for (k, r) in zip(kwn, kwv)
        push!(vals, _deref(r, t, verb, new))
        verb === :mutate && push!(new, k)
    end
    f(t, args...; NamedTuple{kwn}(Tuple(vals))...)
end

"""
    @select(t, picks...; new = old, ...)
    t |> @select(picks...; new = old, ...)

[`select`](@ref) with bare column names: `@select(t, store, -date)` is `select(t, :store,
except(:date))`. A bare name is the column of that name when the table has one, and
otherwise the variable of that name, so `cols = [:a, :b]` and `@select(t, cols)` work;
`:name` is always the column and `\$name` always the variable. `-p` is `except(p)`.
`startswith("re")`, `of_type(Real)`, `everything()` and a function of the name are written
as in the function form. A range of columns `a:c` is an error, and so is a bare name that
is not a column but holds a function (write `\$pred` to use `pred` as a predicate). The
first argument is the table if, when the code runs, it holds or returns a table (a
variable, or a call as in `@select(load(), store)`); otherwise every argument is a column
and the result is the pipe form, a function of a table. A keyword
`new = old` renames while selecting. Always write `@select(t, a)` with parentheses:
without them the macro takes the rest of the line.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0], date = [1, 2, 1]);

julia> names(@select(t, revenue, store))
2-element Vector{Symbol}:
 :revenue
 :store

julia> names(t |> @select(-date))
2-element Vector{Symbol}:
 :store
 :revenue
```
"""
macro select(args...) _expand(:select, args) end
"""
    @rename(t; new = old, ...)
    t |> @rename(new = old, ...)

[`rename`](@ref) with bare column names. `var"new name" = old` names a column with a space.
See [`@select`](@ref) for how a bare name is read.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "B"], revenue = [10.0, 5.0]);

julia> names(@rename(t, rev = revenue))
2-element Vector{Symbol}:
 :store
 :rev
```
"""
macro rename(args...) _expand(:rename, args) end
"""
    @relocate(t, picks...; before = nothing, after = nothing)
    t |> @relocate(picks...; before = nothing, after = nothing)

[`relocate`](@ref) with bare column names; `before` and `after` take a bare name too.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "B"], revenue = [10.0, 5.0], date = [1, 1]);

julia> names(@relocate(t, date; before = store))
3-element Vector{Symbol}:
 :date
 :store
 :revenue
```
"""
macro relocate(args...) _expand(:relocate, args) end
"""
    @pull(t, col)
    t |> @pull(col)

[`pull`](@ref) with a bare column name: the column as a vector.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> @pull(t, revenue)
3-element Vector{Float64}:
 10.0
 20.0
  5.0
```
"""
macro pull(args...) _expand(:pull, args) end
"""
    @mutate(t, name = expression, ...)
    t |> @mutate(name = expression, ...)

[`mutate`](@ref) with bare column names in the expressions. Each expression is a function
of the columns it names, and the operators work element by element:

- `revenue`: the column, if the table has one, else the variable;
- `\$limit`: always the variable (any expression: `\$(limit + 1)`); `:revenue`: always the
  column;
- `+ - * / ^ % ÷ == != ≠ < <= ≤ > >= ≥ ≈ ≉ ! & | ⊻` and `-x`: the dotted operator,
  `.+`, `.==`, …; `// \\ << >> ~` are left as written;
- `a && b`, `a || b`, `!a`: one value per row, three-valued with `missing` like `&`, `|`
  and `!`; a condition that is not `Bool` or `missing` (an `Int`) is an error, not a bitwise
  result; `a < b < c`:
  `(a .< b) .& (b .< c)`; `c ? a : b`: `ifelse.(c, a, b)`, which evaluates both branches;
  `x in s`, `x ∈ s`: `in.(x, Ref(s))`; `x ∉ s`: `∉.(x, Ref(s))`; `"id_\$x"`:
  `string.("id_", x)`, one string per row;
- `sum(revenue)`, `myfun(x)`: unchanged, the function gets whole columns; `log.(revenue)`:
  unchanged, elementwise because you wrote the dot;
- `n()`: the number of rows in the group; `var"unit price"`: the column named `unit price`.

A function that is not elementwise by construction needs the dot from you (`log.(x)`,
`ismissing.(x)`), as in Julia. The tests of one value (`ismissing(x)`, `isnothing(x)`,
`isequal(x, y)`, `isless(x, y)`, `isapprox(x, y)`, `x isa T`, `iszero(x)`, `isfile(x)`, …
and `x === missing`) would give one value for a whole column, so a call that gets a
vector, from a column or from a variable, is an error that names the dotted fix
(`isapprox.(x, y)`); a scalar such as `ismissing(sum(x))` is fine, and `x ≈ y` is already
element by element. To compare two whole vectors on purpose, call your own function. The
full list is in the Design chapter. Questions about the whole column are not errors and
give one value (`isempty(x)`, `issorted(x)`, `allunique(x)`, `issubset(x, s)`, `all(x)`);
`isempty.(x)` tests each string of a column. Names bound inside the expression
(`x -> x + 1`, comprehension variables, `let`) are not columns, and inside a lambda, a
comprehension, a generator or a `do` block the operators are Julia's own, working on
one element. A specification written as `name = t -> …` or `name = [a, b] => f` is the
function form and is used as it is. A later specification sees the columns made by the
earlier ones. A name that is neither a column nor a variable is an error.

[`across`](@ref) is written among the specifications without a name, before the named
ones: `@mutate(t, across([a, b], cumsum), c = a_cumsum + 1)`. Its first argument picks
columns, so a bare name is a column, `-id` is `except(:id)` and `startswith("x")`,
`of_type(Real)` and `everything()` are written as in the function form. Its functions and
`names` are ordinary Julia values, nothing in them is rewritten, and a function gets
whole columns (write `each(sqrt)` for one value at a time). A later specification can read
the columns that `across` makes; `across` written after a named specification is an error.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> @mutate(t, double = revenue * 2).double
3-element Vector{Float64}:
 20.0
 40.0
 10.0

julia> k = 3;

julia> @mutate(t, scaled = revenue * k).scaled
3-element Vector{Float64}:
 30.0
 60.0
 15.0
```
"""
macro mutate(args...) _expand(:mutate, args) end
"""
    @where(t, condition, ...)
    t |> @where(condition, ...)

[`where`](@ref) with bare column names: the rows where every condition is `true`
(`missing` and `false` rows are dropped). See [`@mutate`](@ref) for how an expression is
read. Always write `@where(t, a)` with parentheses: without them the macro takes the rest
of the line. A condition on columns gives one value per row; a condition on variables only
(`@where(t, debug)`) or `n()` (`@where(gt, n() > 1)`) gives one value for the whole table,
or the whole group (`true` and `false` keep every row or none). On a grouped table a
condition on columns may give one value per group too: `@where(g, sum(revenue) > 10)`
keeps whole groups, as SQL `HAVING` does; on a table without groups it is an error. The
function form `where` has no such rule: it takes one value per row, and
`t -> sum(t.x) > 3` is its HAVING. A first condition that contains no bare name
and returns a table is the table (see [`@select`](@ref)), and so is a call of a TableOps
function that returns a table, such as `group_by(t, :g)`, or a pipe whose last stage is
one or a macro call (`t |> group_by(:g)`); for any other call write
`\$(f(x))` or pipe. In a stored pipe a first condition that is a table is evaluated when
the pipe is built, the other conditions each time it is applied.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> limit = 7;

julia> @where(t, revenue > limit).store
2-element Vector{String}:
 "A"
 "A"

julia> g = @group_by(t, store);

julia> @where(g, sum(revenue) > 10).revenue
2-element Vector{Float64}:
 10.0
 20.0

julia> revenue = 100;

julia> @where(t, revenue > 7).store
2-element Vector{String}:
 "A"
 "A"

julia> nrow(@where(t, revenue > \$revenue))
0
```
"""
macro where(args...) _expand(:where, args) end
"""
    @arrange(t, keys...; by_group = false)
    t |> @arrange(keys...; by_group = false)

[`arrange`](@ref) with bare column names; `desc(revenue)` sorts descending. A key is a
column name (or a variable that holds one; `\$key` forces the variable): compute anything
else with [`@mutate`](@ref) first.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> @arrange(t, desc(revenue)).revenue
3-element Vector{Float64}:
 20.0
 10.0
  5.0
```
"""
macro arrange(args...) _expand(:arrange, args) end
"""
    @distinct(t, picks...; keep_all = false)
    t |> @distinct(picks...; keep_all = false)

[`distinct`](@ref) with bare column names.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> @distinct(t, store).store
2-element Vector{String}:
 "A"
 "B"
```
"""
macro distinct(args...) _expand(:distinct, args) end
"""
    @slice(t, rows)
    t |> @slice(rows)

[`slice`](@ref): `rows` is an ordinary Julia expression (a range, a vector), not read for
column names.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> @slice(t, 2:3).revenue
2-element Vector{Float64}:
 20.0
  5.0
```
"""
macro slice(args...) _expand(:slice, args) end
"""
    @slice_head(t; n)
    t |> @slice_head(; n)

[`slice_head`](@ref). The keyword values (`n`, and in the other `@slice_*` macros
`with_ties`, `rng`, `replace`) are ordinary Julia expressions, never column names.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> @slice_head(t; n = 2).revenue
2-element Vector{Float64}:
 10.0
 20.0
```
"""
macro slice_head(args...) _expand(:slice_head, args) end
"""
    @slice_tail(t; n)
    t |> @slice_tail(; n)

[`slice_tail`](@ref); see [`@slice_head`](@ref).

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> @slice_tail(t; n = 1).revenue
1-element Vector{Float64}:
 5.0
```
"""
macro slice_tail(args...) _expand(:slice_tail, args) end
"""
    @slice_min(t, col; n = 1, with_ties = true)
    t |> @slice_min(col; n = 1, with_ties = true)

[`slice_min`](@ref) with a bare column name.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> @slice_min(t, revenue).store
1-element Vector{String}:
 "B"
```
"""
macro slice_min(args...) _expand(:slice_min, args) end
"""
    @slice_max(t, col; n = 1, with_ties = true)
    t |> @slice_max(col; n = 1, with_ties = true)

[`slice_max`](@ref) with a bare column name.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> @slice_max(t, revenue).store
1-element Vector{String}:
 "A"
```
"""
macro slice_max(args...) _expand(:slice_max, args) end
"""
    @slice_sample(t; n, rng, replace = false)
    t |> @slice_sample(; n, rng, replace = false)

[`slice_sample`](@ref); `rng` is required, as in the function form.

# Examples
```jldoctest
julia> using TableOps

julia> struct FirstRNG end

julia> Base.rand(::FirstRNG, r::UnitRange{Int}) = first(r);

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> @slice_sample(t; n = 2, rng = FirstRNG()).revenue
2-element Vector{Float64}:
 10.0
  5.0
```
"""
macro slice_sample(args...) _expand(:slice_sample, args) end
"""
    @group_by(t, picks...; sort = true)
    t |> @group_by(picks...; sort = true)

[`group_by`](@ref) with bare column names.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> @group_by(t, store) isa GroupedTable
true
```
"""
macro group_by(args...) _expand(:group_by, args) end
"""
    @ungroup(gt)
    gt |> @ungroup()

[`ungroup`](@ref).

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> @ungroup(@group_by(t, store)) === t
true
```
"""
macro ungroup(args...) _expand(:ungroup, args) end
"""
    @summarize(t, name = expression, ...)
    t |> @summarize(name = expression, ...)
    @summarise(...)

[`summarize`](@ref) with bare column names. `sum(revenue)` of one column is the function
form `:revenue => sum`, so the fast reductions of [`grouped_reduce`](@ref) apply; any other
expression is a function of exactly the columns it names. `n()` is the number of rows of the
group (the number of rows of the table when it is not grouped), without reading a column.
Every result must be one value per group; see [`@mutate`](@ref) for how an expression is
read. A specification needs a name: `@summarize(t, sum(x))` is an error, and
`t |> @summarize(sum(x))` takes `sum(x)` as the table. Specifications are independent: a
name of an earlier specification is an error; write `:a` or `\$a`. [`across`](@ref) is
written among the specifications without a name, before the named ones, and is read as
under [`@mutate`](@ref). A bare name that it makes is an error: write `\$a` for the
variable.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> r = t |> @group_by(store) |> @summarize(total = sum(revenue), n = n());

julia> r.store, r.total, r.n
(["A", "B"], [30.0, 5.0], [2, 1])
```
"""
macro summarize(args...) _expand(:summarize, args) end
"""
    @summarise(t, name = expression, ...)

The same as [`@summarize`](@ref).

# Examples
```jldoctest
julia> using TableOps

julia> @summarise(Table(; x = [1, 2, 3]), total = sum(x)).total
1-element Vector{Int64}:
 6
```
"""
macro summarise(args...) _expand(:summarize, args) end
"""
    @tally(t, picks...; name = :n)
    t |> @tally(picks...; name = :n)

[`tally`](@ref) with bare column names; `name` is an ordinary Julia value.

# Examples
```jldoctest
julia> using TableOps

julia> t = Table(; store = ["A", "A", "B"], revenue = [10.0, 20.0, 5.0]);

julia> @tally(t, store).n
2-element Vector{Int64}:
 2
 1
```
"""
macro tally(args...) _expand(:tally, args) end

"""
    @inner_join(x, y; by = ...)
    x |> @inner_join(y; by = ...)

[`inner_join`](@ref) with the same arguments. The macro adds nothing to the function: `y`
and the keyword values are ordinary Julia expressions, so a column is written as a Symbol
(`by = :id`), never as a bare name. The first argument is the table when there are two
tables; with one, the result is a function of a table, for `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> x = Table(; id = [1, 2], a = ["p", "q"]); y = Table(; id = [2, 3], b = [20, 30]);

julia> nrow(@inner_join(x, y; by = :id))
1

julia> nrow(x |> @inner_join(y; by = :id))
1
```
"""
macro inner_join(args...) _expand(:inner_join, args) end

"""
    @left_join(x, y; by = ...)
    x |> @left_join(y; by = ...)

[`left_join`](@ref) with the same arguments. The macro adds nothing to the function: `y`
and the keyword values are ordinary Julia expressions, so a column is written as a Symbol
(`by = :id`), never as a bare name. The first argument is the table when there are two
tables; with one, the result is a function of a table, for `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> x = Table(; id = [1, 2], a = ["p", "q"]); y = Table(; id = [2, 3], b = [20, 30]);

julia> nrow(@left_join(x, y; by = :id))
2

julia> nrow(x |> @left_join(y; by = :id))
2
```
"""
macro left_join(args...) _expand(:left_join, args) end

"""
    @right_join(x, y; by = ...)
    x |> @right_join(y; by = ...)

[`right_join`](@ref) with the same arguments. The macro adds nothing to the function: `y`
and the keyword values are ordinary Julia expressions, so a column is written as a Symbol
(`by = :id`), never as a bare name. The first argument is the table when there are two
tables; with one, the result is a function of a table, for `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> x = Table(; id = [1, 2], a = ["p", "q"]); y = Table(; id = [2, 3], b = [20, 30]);

julia> nrow(@right_join(x, y; by = :id))
2

julia> nrow(x |> @right_join(y; by = :id))
2
```
"""
macro right_join(args...) _expand(:right_join, args) end

"""
    @full_join(x, y; by = ...)
    x |> @full_join(y; by = ...)

[`full_join`](@ref) with the same arguments. The macro adds nothing to the function: `y`
and the keyword values are ordinary Julia expressions, so a column is written as a Symbol
(`by = :id`), never as a bare name. The first argument is the table when there are two
tables; with one, the result is a function of a table, for `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> x = Table(; id = [1, 2], a = ["p", "q"]); y = Table(; id = [2, 3], b = [20, 30]);

julia> nrow(@full_join(x, y; by = :id))
3

julia> nrow(x |> @full_join(y; by = :id))
3
```
"""
macro full_join(args...) _expand(:full_join, args) end

"""
    @semi_join(x, y; by = ...)
    x |> @semi_join(y; by = ...)

[`semi_join`](@ref) with the same arguments. The macro adds nothing to the function: `y`
and the keyword values are ordinary Julia expressions, so a column is written as a Symbol
(`by = :id`), never as a bare name. The first argument is the table when there are two
tables; with one, the result is a function of a table, for `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> x = Table(; id = [1, 2], a = ["p", "q"]); y = Table(; id = [2, 3], b = [20, 30]);

julia> nrow(@semi_join(x, y; by = :id))
1

julia> nrow(x |> @semi_join(y; by = :id))
1
```
"""
macro semi_join(args...) _expand(:semi_join, args) end

"""
    @anti_join(x, y; by = ...)
    x |> @anti_join(y; by = ...)

[`anti_join`](@ref) with the same arguments. The macro adds nothing to the function: `y`
and the keyword values are ordinary Julia expressions, so a column is written as a Symbol
(`by = :id`), never as a bare name. The first argument is the table when there are two
tables; with one, the result is a function of a table, for `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> x = Table(; id = [1, 2], a = ["p", "q"]); y = Table(; id = [2, 3], b = [20, 30]);

julia> nrow(@anti_join(x, y; by = :id))
1

julia> nrow(x |> @anti_join(y; by = :id))
1
```
"""
macro anti_join(args...) _expand(:anti_join, args) end

"""
    @cross_join(x, y; suffix = ...)
    x |> @cross_join(y; suffix = ...)

[`cross_join`](@ref) with the same arguments. The macro adds nothing to the function: `y`
and the keyword values are ordinary Julia expressions, so a column is written as a Symbol
(`by = :id`), never as a bare name. The first argument is the table when there are two
tables; with one, the result is a function of a table, for `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> x = Table(; id = [1, 2], a = ["p", "q"]); y = Table(; id = [2, 3], b = [20, 30]);

julia> @cross_join(Table(; a = [1, 2]), Table(; b = [3])).b
2-element Vector{Int64}:
 3
 3

julia> nrow(Table(; a = [1, 2]) |> @cross_join(Table(; b = [3])))
2
```
"""
macro cross_join(args...) _expand(:cross_join, args) end

"""
    @bind_rows(x, y, more...; id = nothing, name = table, ...)
    x |> @bind_rows(y; id = nothing)

[`bind_rows`](@ref) with the same arguments. The macro adds nothing to the function: the
tables and the options are ordinary Julia expressions, never column names. The first
argument is the table when there are two or more tables; with one, the result is a function
of a table, for `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> x = Table(; a = [1]); y = Table(; a = [2]);

julia> @bind_rows(x, y; id = :src).src
2-element Vector{String}:
 "1"
 "2"

julia> (x |> @bind_rows(y)).a
2-element Vector{Int64}:
 1
 2
```
"""
macro bind_rows(args...) _expand(:bind_rows, args) end

"""
    @bind_cols(x, y, more...)
    x |> @bind_cols(y)

[`bind_cols`](@ref) with the same arguments. The macro adds nothing to the function: the
tables are ordinary Julia expressions, never column names. The first argument is the table
when there are two or more tables; with one, the result is a function of a table, for `|>`.

# Examples
```jldoctest
julia> using TableOps

julia> x = Table(; a = [1, 2]); y = Table(; b = ["u", "v"]);

julia> names(@bind_cols(x, y))
2-element Vector{Symbol}:
 :a
 :b

julia> names(x |> @bind_cols(y))
2-element Vector{Symbol}:
 :a
 :b
```
"""
macro bind_cols(args...) _expand(:bind_cols, args) end

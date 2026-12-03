using Test, TableOps

msg(f) = try f(); nothing catch e e isa ArgumentError ? e.msg : rethrow() end

function same_table(a, b)
    (a isa TableOps.GroupedTable) == (b isa TableOps.GroupedTable) || return false
    if a isa TableOps.GroupedTable
        getfield(a, :keys) == getfield(b, :keys) || return false
        ia, ib = getfield(a, :index), getfield(b, :index)
        all(f -> getfield(ia, f) == getfield(ib, f), fieldnames(TableOps.GroupIndex)) ||
            return false
        return same_table(getfield(a, :parent), getfield(b, :parent))
    end
    (a isa TableOps.PanelTable) == (b isa TableOps.PanelTable) || return false
    if a isa TableOps.PanelTable
        getfield(a, :id) == getfield(b, :id) && getfield(a, :time) == getfield(b, :time) ||
            return false
        ia, ib = getfield(a, :series), getfield(b, :series)
        all(f -> getfield(ia, f) == getfield(ib, f), fieldnames(TableOps.GroupIndex)) ||
            return false
        return same_table(getfield(a, :table), getfield(b, :table))
    end
    na, nb = getfield(a, :names), getfield(b, :names)
    na == nb || return false
    ca, cb = getfield(a, :columns), getfield(b, :columns)
    for i in eachindex(ca)
        eltype(ca[i]) === eltype(cb[i]) && isequal(ca[i], cb[i]) || return false
    end
    return true
end

function snapshot(t)
    t = Table(t)
    cols = collect(AbstractVector, getfield(t, :columns))
    return (copy(getfield(t, :names)), cols, map(copy, cols), copy(getfield(t, :lookup)))
end

function unchanged(t, snap)
    t = Table(t)
    names, cols, vals, lookup = snap
    getfield(t, :names) == names || return false
    getfield(t, :lookup) == lookup || return false
    cur = getfield(t, :columns)
    length(cur) == length(cols) || return false
    return all(i -> cur[i] === cols[i] && isequal(cur[i], vals[i]), eachindex(cols))
end

is_concrete_eltype(T::Type) = T === Missing || isconcretetype(nonmissingtype(T))

function check_forms_agree(verb, t, args...; kw...)
    y = verb(t, args...; kw...)
    @test same_table(y, verb(args...; kw...)(t))
    return y
end

function check_input_unchanged(f, t)
    t = Table(t)
    snap = snapshot(t)
    y = f(t)
    @test unchanged(t, snap)
    return y
end

function check_concrete_eltypes(t)
    t = Table(t)
    bad = [n for (n, c) in zip(getfield(t, :names), getfield(t, :columns))
           if !is_concrete_eltype(eltype(c))]
    @test bad == Symbol[]
end

function check_grouped_input_unchanged(f, gt)
    snap = snapshot(getfield(gt, :parent))
    ix = getfield(gt, :index)
    saved = map(n -> copy(getfield(ix, n)), (:codes, :perm, :starts))
    keys = copy(getfield(gt, :keys))
    y = f(gt)
    @test unchanged(getfield(gt, :parent), snap)
    @test getfield(gt, :keys) == keys
    @test map(n -> getfield(ix, n), (:codes, :perm, :starts)) == saved
    return y
end

function check_panel_unchanged(f, p)
    snap = snapshot(getfield(p, :table))
    ix = getfield(p, :series)
    saved = map(n -> copy(getfield(ix, n)), (:codes, :perm, :starts))
    id = copy(getfield(p, :id))
    y = f(p)
    @test unchanged(getfield(p, :table), snap)
    @test getfield(p, :id) == id
    @test map(n -> getfield(ix, n), (:codes, :perm, :starts)) == saved
    return y
end

# Both macro forms must give the expected table.
macro check_macro(expected, call)
    Meta.isexpr(call, :macrocall) || error("@check_macro needs a macro call")
    args = call.args[3:end]
    params = [a for a in args if Meta.isexpr(a, :parameters)]
    rest = [a for a in args if !Meta.isexpr(a, :parameters)]
    pipe = Expr(:macrocall, call.args[1], call.args[2], params..., rest[2:end]...)
    quote
        y = $(esc(call))
        @test same_table(y, $(esc(expected)))
        @test same_table($(esc(rest[1])) |> $(esc(pipe)), y)
        y
    end
end

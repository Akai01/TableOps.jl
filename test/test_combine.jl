using Test, TableOps, StableRNGs
isdefined(@__MODULE__, :same_table) || include("checks.jl")
isdefined(@__MODULE__, :um) || (um(T) = Union{Missing,T})
bn(t) = getfield(t, :names)
ccol(t, n::Symbol) = getfield(t, :columns)[getfield(t, :lookup)[n]]

# A vector of another package's kind: a pool and references.
struct CPooled <: AbstractVector{String}
    refs::Vector{Int}
    pool::Vector{String}
end
Base.size(p::CPooled) = size(p.refs)
Base.getindex(p::CPooled, i::Int) = p.pool[p.refs[i]]

@testset "bind_rows: names, order and types" begin
    a = Table(; x = [1, 2], y = ["p", "q"])
    b = Table(; y = ["r"], z = [2.5], x = [3])
    r = bind_rows(a, b)
    @test bn(r) == [:x, :y, :z]
    @test ccol(r, :x) == [1, 2, 3] && ccol(r, :x) isa Vector{Int}
    @test ccol(r, :y) == ["p", "q", "r"] && ccol(r, :y) isa Vector{String}
    @test isequal(ccol(r, :z), [missing, missing, 2.5])
    @test ccol(r, :z) isa Vector{um(Float64)}
    # new names follow the first table's, in order of appearance
    r = bind_rows(a, Table(; w = [1]), Table(; z = [2.0], y = ["k"]))
    @test bn(r) == [:x, :y, :w, :z]
    @test isequal(ccol(r, :x), [1, 2, missing, missing]) && ccol(r, :x) isa Vector{um(Int)}
    @test isequal(ccol(r, :w), [missing, missing, 1, missing])
    @test isequal(ccol(r, :y), ["p", "q", missing, "k"])
    @test isequal(ccol(r, :z), [missing, missing, missing, 2.0])
    # the same columns in another order: the first table's order
    r = bind_rows(a, Table(; y = ["r"], x = [3]))
    @test bn(r) == [:x, :y] && ccol(r, :x) == [1, 2, 3] && ccol(r, :y) == ["p", "q", "r"]
    @test ccol(r, :x) isa Vector{Int} && ccol(r, :y) isa Vector{String}
    # three tables, two in the pipe form of the first
    @test same_table(bind_rows(a, a, a), bind_rows(a, bind_rows(a, a)))
    # a table that is a Tables.jl table but not a Table
    r = bind_rows(a, (x = [9], y = ["z"]))
    @test ccol(r, :x) == [1, 2, 9] && ccol(r, :y) == ["p", "q", "z"]
    r = bind_rows((x = [1],), [(x = 2,), (x = 3,)])
    @test ccol(r, :x) == [1, 2, 3]
    # Unicode names and names with spaces
    u1 = Table(; var"unit price" = [1.5], 名前 = ["a"])
    u2 = Table(; 名前 = ["b"], var"unit price" = [2.5])
    r = bind_rows(u1, u2)
    @test bn(r) == [Symbol("unit price"), :名前]
    @test ccol(r, Symbol("unit price")) == [1.5, 2.5] && ccol(r, :名前) == ["a", "b"]
end

@testset "bind_rows: the combine rule" begin
    f(x, y) = ccol(bind_rows(Table(; v = x), Table(; v = y)), :v)
    @test f([1], [2.5]) == [1.0, 2.5] && f([1], [2.5]) isa Vector{Float64}
    @test f([1.5], [2]) isa Vector{Float64}
    @test f(Int8[1], UInt8[200]) == [1, 200] && f(Int8[1], UInt8[200]) isa Vector{Int16}
    @test f(UInt64[1], [-2]) == [1, -2] && f(UInt64[1], [-2]) isa Vector{Int128}
    @test f(Float32[1.5], [2]) isa Vector{Float64}
    @test f(Float16[1.5], Float32[2.5]) isa Vector{Float32}
    @test f(Int8[1], Int64[2]) isa Vector{Int}
    @test f([true], [false]) isa Vector{Bool}
    @test f([1], Union{Missing,Int}[2]) isa Vector{um(Int)}
    @test isequal(f([1], Union{Missing,Float64}[missing]), [1.0, missing])
    @test f([1], Union{Missing,Float64}[missing]) isa Vector{um(Float64)}
    # -0.0 and NaN are kept
    r = f([-0.0], [1])
    @test signbit(r[1]) && r isa Vector{Float64}
    @test isequal(f([NaN], [1]), [NaN, 1.0])
    # text types of every kind
    ss = SubString("abc", 1, 2)
    gs = Test.GenericString("gs")
    @test f(["a"], [ss]) == ["a", "ab"] && f(["a"], [ss]) isa Vector{String}
    @test f([ss], [gs]) == ["ab", "gs"] && f([ss], [gs]) isa Vector{String}
    @test f([ss], [ss]) isa Vector{SubString{String}}
    @test f(Union{Missing,SubString{String}}[ss], ["a"]) isa Vector{um(String)}
    # a column that is all missing takes the type of the others
    @test isequal(f(Missing[missing], [1]), [missing, 1])
    @test f(Missing[missing], [1]) isa Vector{um(Int)}
    @test f(["a"], Missing[missing]) isa Vector{um(String)}
    @test f(Missing[missing], Missing[missing]) isa Vector{Missing}
    @test f(Missing[], Missing[missing]) isa Vector{Missing}
    # the types decide, even for a table with no rows
    @test f(Int[], [1.5]) isa Vector{Float64}
    @test f(Int[], Int[]) isa Vector{Int}
    @test f(Union{Missing,Int}[], Int[]) isa Vector{um(Int)}
    # an abstract element type stays when both tables have it
    @test f(Any[1, "a"], Any[:b]) isa Vector{Any}
    @test f(Any[1, "a"], Any[:b]) == [1, "a", :b]
    # errors
    mix(a, b, i = 1, j = 2) = "bind_rows: a column has types that do not combine. " *
        "Got v holds $a in table $i and $b in table $j. Numbers combine with numbers " *
        "and text with text; any other mix is an error. Convert the column in one " *
        "table first, for example with mutate."
    @test msg(() -> f([1], ["a"])) == mix("Int64", "String")
    @test msg(() -> f(["a"], [1.5])) == mix("String", "Float64")
    @test msg(() -> f([true], [1])) == mix("Bool", "Int64")
    @test msg(() -> f([:a], ["a"])) == mix("Symbol", "String")
    @test msg(() -> f(['a'], ["a"])) == mix("Char", "String")
    @test msg(() -> f([UInt128(1)], Int8[1])) == mix("UInt128", "Int8")
    @test msg(() -> f([big(1)], [1])) == mix("BigInt", "Int64")
    @test msg(() -> f([1//2], [1])) == mix("Rational{Int64}", "Int64")
    @test msg(() -> f([1 + 2im], [1])) == mix("Complex{Int64}", "Int64")
    @test msg(() -> f(Any[1], [2])) == mix("Any", "Int64")
    @test msg(() -> f(Int[], ["a"])) == mix("Int64", "String")
    @test msg(() -> bind_rows(Table(; v = [1]), Table(; w = [1]),
        Table(; v = ["a"]))) == mix("Int64", "String", 1, 3)
    @test msg(() -> bind_rows(Table(; v = ["a"]), Table(; v = [1.5]),
        Table(; v = [1]))) == mix("String", "Float64", 1, 2)
    inex = "bind_rows: an integer has no exact Float64 value. "
    fix = " Convert the column to Float64 or to integers yourself. " *
        "Float64 holds every integer up to 2^53."
    @test msg(() -> f([2^53 + 1], [0.5])) ==
        inex * "Got v holds 9007199254740993 in table 1." * fix
    @test msg(() -> f([0.5], [-2^53 - 1])) ==
        inex * "Got v holds -9007199254740993 in table 2." * fix
    @test f([2^53], [0.5])[1] === 9007199254740992.0
    @test f([2^53 + 1], Int8[1]) == [2^53 + 1, 1]
end

@testset "bind_rows: id" begin
    a = Table(; x = [1, 2], y = ["p", "q"])
    b = Table(; y = ["r"], z = [2.5], x = [3])
    r = bind_rows(a, b; id = :src)
    @test bn(r) == [:src, :x, :y, :z]
    @test ccol(r, :src) == ["1", "1", "2"] && ccol(r, :src) isa Vector{String}
    r = bind_rows(a; second = b, id = "src")
    @test ccol(r, :src) == ["1", "1", "second"]
    r = bind_rows(a, a; first = a, second = b, id = :s)
    @test ccol(r, :s) == ["1", "1", "2", "2", "first", "first", "second"]
    # the pipe form counts the left table first
    @test ccol(a |> bind_rows(b; id = :src), :src) == ["1", "1", "2"]
    @test ccol(a |> bind_rows(next = b; id = :src), :src) == ["1", "1", "next"]
    # a table with no rows adds none
    r = bind_rows(a, Table(; x = Int[], y = String[]), b; id = :src)
    @test ccol(r, :src) == ["1", "1", "3"]
    # Unicode and spaced names
    r = bind_rows(a, b; id = Symbol("source table"))
    @test bn(r)[1] == Symbol("source table")
    r = bind_rows(a; var"first table" = b, id = :src)
    @test ccol(r, :src) == ["1", "1", "first table"]
    # errors
    @test msg(() -> bind_rows(a, b; id = :x)) ==
        "bind_rows: the id column has the name of a column. Got :x. Choose another " *
        "name, for example id = :source, or rename the column first."
    @test msg(() -> a |> bind_rows(b; id = :z)) ==
        "bind_rows: the id column has the name of a column. Got :z. Choose another " *
        "name, for example id = :source, or rename the column first."
    @test msg(() -> bind_rows(a, b; id = 1)) ==
        "bind_rows: id must be a column name. Got 1. Write id = :source, or leave " *
        "it out."
    @test msg(() -> bind_rows(a, b; first = a)) ==
        "bind_rows: table names need an id column. Got first. Write id = :source to " *
        "record the names, or give the tables without names."
    @test msg(() -> bind_rows(a, b; first = a, second = b)) ==
        "bind_rows: table names need an id column. Got first, second. Write id = " *
        ":source to record the names, or give the tables without names."
    @test msg(() -> bind_rows(a, b; var"2" = a, id = :s)) ==
        "bind_rows: two tables have the same source label. Got \"2\". Give the " *
        "tables other names, or none."
    @test msg(() -> bind_rows(a, b; other = 5)) ==
        "bind_rows: an option that is not known, or a value that is not a table. " *
        "Got other = 5. The only option is id; give a table as name = table."
    @test msg(() -> bind_rows(a, b; idd = :s)) ==
        "bind_rows: an option that is not known, or a value that is not a table. " *
        "Got idd = :s. The only option is id; give a table as name = table."
end

@testset "bind_rows: no tables, one table, empty tables" begin
    a = Table(; x = [1, 2], y = ["p", "q"])
    none = "bind_rows: no tables given. Got no tables. " *
        "Write bind_rows(x, y), or x |> bind_rows(y)."
    @test msg(() -> bind_rows()) == none
    @test msg(() -> bind_rows(; id = :s)) == none
    @test bind_rows(a) isa Function
    @test same_table(a |> bind_rows(Table(; x = [3], y = ["r"])),
        Table(; x = [1, 2, 3], y = ["p", "q", "r"]))
    @test msg(() -> bind_rows(3, a)) ==
        "bind_rows: input is not a Tables.jl table. Got Int64. Pass a NamedTuple of " *
        "vectors, a vector of NamedTuples or another Tables.jl table; collect a " *
        "generator first: Table(collect(x))."
    @test msg(() -> bind_rows(3)) == msg(() -> bind_rows(3, a))
    @test msg(() -> (bind_rows(a)(3))) ==
        "bind_rows: input is not a Tables.jl table. Got Int64. Pass a NamedTuple of " *
        "vectors, a vector of NamedTuples or another Tables.jl table; collect a " *
        "generator first: Table(collect(x))."
    # no rows
    z = Table(; x = Int[], y = String[])
    @test same_table(bind_rows(z, z), z)
    @test same_table(bind_rows(z, a), a)
    @test same_table(bind_rows(a, z), a)
    r = bind_rows(z, Table(; x = [1.5], w = ['c']))
    @test bn(r) == [:x, :y, :w]
    @test r.x == [1.5] && r.x isa Vector{Float64}
    @test isequal(r.y, [missing]) && r.y isa Vector{um(String)}
    @test r.w == ['c'] && r.w isa Vector{um(Char)}
    # an absent column makes a union even when no row is absent
    r = bind_rows(Table(; x = [1]), Table(; y = Int[]))
    @test r.x isa Vector{um(Int)} && r.y isa Vector{um(Int)} && nrow(r) == 1
    # no columns: skipped, so no column becomes missing
    @test same_table(bind_rows(Table(), a), a)
    @test same_table(bind_rows(a, Table(), a), bind_rows(a, a))
    @test same_table(bind_rows(Table(), Table()), Table())
    @test ccol(bind_rows(Table(), a; id = :s), :s) == ["2", "2"]
    r = bind_rows(Table(), Table(); id = :s)
    @test bn(r) == [:s] && nrow(r) == 0 && ccol(r, :s) isa Vector{String}
    # one row
    @test same_table(bind_rows(Table(; x = [1]), Table(; x = [2])), Table(; x = [1, 2]))
end

@testset "bind_rows: inputs, results, a reference" begin
    a = Table(; x = [1, 2], y = ["p", "q"])
    b = Table(; y = ["r"], z = [2.5], x = [3])
    sa, sb = snapshot(a), snapshot(b)
    r = bind_rows(a, b; id = :s)
    @test unchanged(a, sa) && unchanged(b, sb)
    check_concrete_eltypes(r)
    cols = getfield(r, :columns)
    @test !any(c -> any(d -> c === d, getfield(a, :columns)), cols)
    @test !any(c -> any(d -> c === d, getfield(b, :columns)), cols)
    check_input_unchanged(t -> bind_rows(t, b), a)
    # a column of another package's kind
    r = bind_rows(Table(; k = CPooled([2, 1, 2], ["a", "b"])), Table(; k = ["z"]))
    @test r.k == ["b", "a", "b", "z"] && r.k isa Vector{String}
    # against a loop on random tables
    rng = StableRNG(2026)
    pool = (a = Int, b = Float64, c = String, d = um(Int))
    gen(T, n) = T === Int ? rand(rng, -5:5, n) : T === Float64 ? randn(rng, n) :
        T === String ? [string(rand(rng, 'a':'e')) for _ in 1:n] :
        Union{Missing,Int}[rand(rng) < 0.3 ? missing : rand(rng, 1:9) for _ in 1:n]
    for _ in 1:60
        tabs = Table[]
        for _ in 1:rand(rng, 2:5)
            nm = [k for k in keys(pool) if rand(rng) < 0.6]
            nm = nm[sortperm(rand(rng, length(nm)))]
            n = rand(rng, 0:6)
            push!(tabs, Table(; (k => gen(pool[k], n) for k in nm)...))
        end
        r = bind_rows(tabs...)
        order = Symbol[]
        for t in tabs, k in bn(t)
            k in order || push!(order, k)
        end
        @test bn(r) == order
        for k in order
            want = Any[]
            for t in tabs
                append!(want, k in bn(t) ? collect(ccol(t, k)) : fill(missing, nrow(t)))
            end
            @test isequal(collect(ccol(r, k)), want)
            absent = any(t -> !isempty(bn(t)) && !(k in bn(t)), tabs)
            T = pool[k]
            @test eltype(ccol(r, k)) === (absent ? Union{Missing,nonmissingtype(T)} : T)
        end
    end
end

@testset "bind_rows: panels and groups" begin
    mk(; kw...) = PanelTable(Table(; kw...); id = :s, time = :t)
    p1 = mk(s = ["a", "a"], t = [1, 2], v = [1.0, 2.0])
    p2 = mk(s = ["a", "b"], t = [3, 1], v = [5.0, 6.0])
    r = bind_rows(p1, p2)
    @test r isa PanelTable && panel_id(r) == [:s] && panel_time(r) == :t
    @test same_table(r, mk(s = ["a", "a", "a", "b"], t = [1, 2, 3, 1],
        v = [1.0, 2.0, 5.0, 6.0]))
    @test nseries(r) == 2
    # interleaved rows of one series come out in panel order
    q1 = mk(s = ["a", "b"], t = [1, 1], v = [1.0, 2.0])
    q2 = mk(s = ["a", "b"], t = [2, 2], v = [3.0, 4.0])
    @test same_table(bind_rows(q1, q2), mk(s = ["a", "a", "b", "b"], t = [1, 2, 1, 2],
        v = [1.0, 3.0, 2.0, 4.0]))
    @test same_table(bind_rows(q2, q1), bind_rows(q1, q2))
    # id, absent columns and the pipe form
    r = bind_rows(p1, mk(s = ["b"], t = [1], w = ["x"]); id = :src)
    @test r isa PanelTable && getfield(r, :table) isa Table
    @test names(r) == [:src, :s, :t, :v, :w]
    @test r.src == ["1", "1", "2"] && r.s == ["a", "a", "b"]
    @test isequal(r.v, [1.0, 2.0, missing]) && isequal(r.w, [missing, missing, "x"])
    @test same_table(p1 |> bind_rows(p2), bind_rows(p1, p2))
    @test same_table(bind_rows(p1; next = p2, id = :src) |> as_table,
        bind_rows(as_table(p1), as_table(p2); id = :src) |> as_table |>
        t -> mutate(t; src = :src => each(s -> s == "2" ? "next" : s)))
    # a time of two number types, and a panel without an id
    r = bind_rows(mk(s = ["a"], t = [1], v = [1.0]), mk(s = ["a"], t = [2.5], v = [2.0]))
    @test r isa PanelTable && r.t == [1.0, 2.5] && r.t isa Vector{Float64}
    u1 = PanelTable((t = [1, 2], v = [1, 2]); time = :t)
    u2 = PanelTable((t = [3], v = [3]); time = :t)
    r = bind_rows(u1, u2)
    @test r isa PanelTable && panel_id(r) == Symbol[] && r.v == [1, 2, 3]
    # panels with no rows
    z = mk(s = String[], t = Int[], v = Float64[])
    @test same_table(bind_rows(z, p1), p1) && same_table(bind_rows(p1, z), p1)
    @test nrow(bind_rows(z, z)) == 0 && bind_rows(z, z) isa PanelTable
    @test same_table(bind_rows(p1, Table()), p1)
    @test same_table(bind_rows(Table(), p1), p1)
    check_panel_unchanged(p -> bind_rows(p, p2), p1)
    # an (id, time) pair twice is an error naming pair and rows
    dup = "bind_rows: an (id, time) pair is not unique. Got s = \"a\", t = 2 in rows " *
        "2 and 3. Rows are numbered across the tables, the first table first. Drop " *
        "the repeats from one table, or call as_table on the panels."
    @test msg(() -> bind_rows(p1, mk(s = ["a"], t = [2], v = [9.0]))) == dup
    @test msg(() -> p1 |> bind_rows(mk(s = ["a"], t = [2], v = [9.0]))) == dup
    @test msg(() -> bind_rows(p1, p1)) ==
        "bind_rows: an (id, time) pair is not unique. Got s = \"a\", t = 1 in rows " *
        "1 and 3. Rows are numbered across the tables, the first table first. Drop " *
        "the repeats from one table, or call as_table on the panels."
    # a panel and a plain table, or another id or time
    fixp = " Bind panels with the same id and time, or call as_table on the panels " *
        "first to get a plain table."
    kind = "a panel (id = [:s], time = :t)"
    @test msg(() -> bind_rows(p1, Table(; s = ["c"], t = [1], v = [1.0]))) ==
        "bind_rows: panels can only be bound to panels with the same id and time. " *
        "Got table 2 is a Table, table 1 is $kind." * fixp
    @test msg(() -> bind_rows(Table(; s = ["c"], t = [1]), p1)) ==
        "bind_rows: panels can only be bound to panels with the same id and time. " *
        "Got table 1 is a Table, table 2 is $kind." * fixp
    other = PanelTable((r = ["a"], t = [1], v = [1.0]); id = :r, time = :t)
    @test msg(() -> bind_rows(p1, other)) ==
        "bind_rows: panels can only be bound to panels with the same id and time. " *
        "Got table 2 is a panel (id = [:r], time = :t), table 1 is $kind." * fixp
    other = PanelTable((s = ["a"], d = [1], v = [1.0]); id = :s, time = :d)
    @test msg(() -> bind_rows(p1, p2, other)) ==
        "bind_rows: panels can only be bound to panels with the same id and time. " *
        "Got table 3 is a panel (id = [:s], time = :d), table 1 is $kind." * fixp
    # a column that does not combine is named
    @test msg(() -> bind_rows(p1, mk(s = ["b"], t = [1], v = ["x"]))) ==
        "bind_rows: a column has types that do not combine. Got v holds Float64 in " *
        "table 1 and String in table 2. Numbers combine with numbers and text with " *
        "text; any other mix is an error. Convert the column in one table first, " *
        "for example with mutate."
    # an id column of a panel with another type
    @test msg(() -> bind_rows(p1, mk(s = [1], t = [1], v = [1.0]))) ==
        "bind_rows: a column has types that do not combine. Got s holds String in " *
        "table 1 and Int64 in table 2. Numbers combine with numbers and text with " *
        "text; any other mix is an error. Convert the column in one table first, " *
        "for example with mutate."
    # grouped tables are refused
    g = group_by(Table(; k = [1, 2], v = [3, 4]), :k)
    gfix = " Call ungroup first, combine, and call group_by again after."
    @test msg(() -> bind_rows(g, g)) ==
        "bind_rows: the result does not keep the groups. Got table 1 is a grouped " *
        "table." * gfix
    @test msg(() -> bind_rows(Table(; k = [1], v = [1]), g)) ==
        "bind_rows: the result does not keep the groups. Got table 2 is a grouped " *
        "table." * gfix
    @test msg(() -> g |> bind_rows(Table(; k = [1], v = [1]))) ==
        "bind_rows: the result does not keep the groups. Got table 1 is a grouped " *
        "table." * gfix
    @test msg(() -> bind_rows(group_by(p1, :s), p2)) ==
        "bind_rows: the result does not keep the groups. Got table 1 is a grouped " *
        "table." * gfix
    @test same_table(bind_rows(ungroup(g), ungroup(g)),
        Table(; k = [1, 2, 1, 2], v = [3, 4, 3, 4]))
end

@testset "bind_cols" begin
    a = Table(; x = [1, 2], y = ["p", "q"])
    b = Table(; z = [2.5, missing], w = [true, false])
    r = bind_cols(a, b)
    @test r isa Table && bn(r) == [:x, :y, :z, :w]
    @test same_table(r, Table(; x = [1, 2], y = ["p", "q"], z = [2.5, missing],
        w = [true, false]))
    @test ccol(r, :x) === ccol(a, :x) && ccol(r, :z) === ccol(b, :z)
    @test ccol(r, :z) isa Vector{um(Float64)}
    # three tables, and tables that are not a Table
    r = bind_cols(a, (c = [0, 1],), [(d = 'a',), (d = 'b',)])
    @test bn(r) == [:x, :y, :c, :d] && ccol(r, :d) == ['a', 'b']
    @test same_table(bind_cols(a, b, Table(; v = [7, 8])),
        bind_cols(bind_cols(a, b), Table(; v = [7, 8])))
    # the pipe form
    @test same_table(a |> bind_cols(b), bind_cols(a, b))
    @test bind_cols(b) isa Function
    # no rows, and one row
    z, w = Table(; x = Int[]), Table(; y = String[])
    @test same_table(bind_cols(z, w), Table(; x = Int[], y = String[]))
    @test same_table(bind_cols(Table(; x = [1]), Table(; y = ["a"])),
        Table(; x = [1], y = ["a"]))
    # tables with no columns are skipped, whatever their place
    @test same_table(bind_cols(Table(), a), a) && same_table(bind_cols(a, Table()), a)
    @test same_table(bind_cols(a, Table(), b), bind_cols(a, b))
    @test same_table(bind_cols(Table(), Table()), Table())
    @test ccol(bind_cols(Table(), a), :x) === ccol(a, :x)
    # Unicode and spaced names
    r = bind_cols(Table(; var"unit price" = [1.5]), Table(; 名前 = ["a"]))
    @test bn(r) == [Symbol("unit price"), :名前]
    # errors
    rows = "Rows are paired by position, never recycled or padded. Match rows by a " *
        "key with a join, or repeat one value with mutate."
    @test msg(() -> bind_cols(a, Table(; w = [1]))) ==
        "bind_cols: the tables have different numbers of rows. Got table 1 has 2 " *
        "rows, table 2 has 1 row. " * rows
    @test msg(() -> bind_cols(a, Table(; w = [1, 2, 3]))) ==
        "bind_cols: the tables have different numbers of rows. Got table 1 has 2 " *
        "rows, table 2 has 3 rows. " * rows
    @test msg(() -> bind_cols(Table(; v = Int[]), Table(; w = [1]), Table(; u = [1]))) ==
        "bind_cols: the tables have different numbers of rows. Got table 1 has 0 " *
        "rows, table 2 has 1 row, table 3 has 1 row. " * rows
    @test msg(() -> a |> bind_cols(Table(; w = [1, 2, 3]))) ==
        "bind_cols: the tables have different numbers of rows. Got table 1 has 2 " *
        "rows, table 2 has 3 rows. " * rows
    @test msg(() -> bind_cols(a, Table(), Table(; w = [1, 2, 3]))) ==
        "bind_cols: the tables have different numbers of rows. Got table 1 has 2 " *
        "rows, table 3 has 3 rows. " * rows
    dupfix = "Rename one first, for example rename(t, new_name = :x), or leave it " *
        "out with select."
    @test msg(() -> bind_cols(a, Table(; x = [3, 4]))) ==
        "bind_cols: a column name is in two tables. Got x is in tables 1 and 2. " *
        dupfix
    @test msg(() -> bind_cols(a, b, Table(; x = [3, 4]))) ==
        "bind_cols: a column name is in two tables. Got x is in tables 1 and 3. " *
        dupfix
    @test msg(() -> bind_cols(Table(; var"a b" = [1]), Table(; var"a b" = [2]))) ==
        "bind_cols: a column name is in two tables. Got a b is in tables 1 and 2. " *
        "Rename one first, for example rename(t, new_name = Symbol(\"a b\")), or " *
        "leave it out with select."
    @test msg(() -> bind_cols()) ==
        "bind_cols: no tables given. Got no tables. " *
        "Write bind_cols(x, y), or x |> bind_cols(y)."
    @test msg(() -> bind_cols(3)) ==
        "bind_cols: input is not a Tables.jl table. Got Int64. Pass a NamedTuple of " *
        "vectors, a vector of NamedTuples or another Tables.jl table; collect a " *
        "generator first: Table(collect(x))."
    @test msg(() -> bind_cols(a, 3)) == msg(() -> bind_cols(3))
    # inputs
    sa, sb = snapshot(a), snapshot(b)
    bind_cols(a, b)
    @test unchanged(a, sa) && unchanged(b, sb)
    check_input_unchanged(t -> bind_cols(t, b), a)
    check_concrete_eltypes(bind_cols(a, b))
end

@testset "bind_cols: panels and groups" begin
    mk(; kw...) = PanelTable(Table(; kw...); id = :s, time = :t)
    p = mk(s = ["a", "a", "b"], t = [1, 2, 1], v = [1.0, 2.0, 3.0])
    w = Table(; w = ["x", "y", "z"])
    refuse(k, kind = "a panel (id = [:s], time = :t)", by = "[:s, :t]") =
        "bind_cols: rows are paired by position, but a panel keeps its rows sorted " *
        "by id and time, so the rows of another table may not line up. Got table $k " *
        "is $kind. Match rows by key with left_join(p, t; by = $by), or call " *
        "as_table(p) first when the rows are known to line up."
    # a panel in the first and in a later position is refused
    @test msg(() -> bind_cols(p, w)) == refuse(1)
    @test msg(() -> bind_cols(w, p)) == refuse(2)
    @test msg(() -> bind_cols(w, Table(; n = [1, 2, 3]), p)) == refuse(3)
    @test msg(() -> p |> bind_cols(w)) == refuse(1)
    @test msg(() -> w |> bind_cols(p)) == refuse(2)
    @test msg(() -> bind_cols(p, mk(s = ["a", "a", "b"], t = [1, 2, 1]))) == refuse(1)
    # a panel with other names, and one without an id
    q = PanelTable((g = ["a", "b"], h = ["x", "y"], d = [1, 2]); id = [:g, :h], time = :d)
    @test msg(() -> bind_cols(q, Table(; n = [1, 2]))) ==
        refuse(1, "a panel (id = [:g, :h], time = :d)", "[:g, :h, :d]")
    u = PanelTable((t = [1, 2], v = [1, 2]); time = :t)
    @test msg(() -> bind_cols(Table(; n = [1, 2]), u)) ==
        refuse(2, "a panel (id = Symbol[], time = :t)", "[:t]")
    # a grouped panel, first or later
    gp = group_by(p, :s)
    @test msg(() -> bind_cols(gp, w)) == refuse(1)
    @test msg(() -> bind_cols(w, gp)) == refuse(2)
    check_panel_unchanged(x -> (try bind_cols(x, w) catch; nothing end), p)
    # as_table first: the rows follow the panel's order
    unsorted = (s = ["b", "a", "a"], t = [1, 2, 1], v = [3.0, 2.0, 1.0])
    r = bind_cols(as_table(PanelTable(unsorted; id = :s, time = :t)),
        Table(; k = [10, 20, 30]))
    @test r isa Table && r.v == [1.0, 2.0, 3.0] && r.k == [10, 20, 30]
    @test bind_cols(as_table(p), w) isa Table
    # groups of a plain first table are kept
    g = group_by(Table(; k = [2, 1, 2], v = [1, 2, 3]), :k)
    r = bind_cols(g, w)
    @test r isa GroupedTable && getfield(r, :keys) == [:k]
    @test same_table(r, group_by(Table(; k = [2, 1, 2], v = [1, 2, 3],
        w = ["x", "y", "z"]), :k))
    @test getfield(r, :index) === getfield(g, :index)
    check_grouped_input_unchanged(q -> bind_cols(q, w), g)
    r = bind_cols(w, g)
    @test r isa Table && bn(r) == [:w, :k, :v]
    @test msg(() -> bind_cols(g, Table(; k = [1, 2, 3]))) ==
        "bind_cols: a column name is in two tables. Got k is in tables 1 and 2. " *
        "Rename one first, for example rename(t, new_name = :k), or leave it out " *
        "with select."
end

@testset "set operations: rows, order and values" begin
    u = Table(; k = [1.0, 2.0, 2.0, missing, NaN, 0.0, missing],
        s = ["a", "b", "b", "c", "d", "e", "c"])
    v = Table(; s = ["b", "c", "d", "e", "f"], k = [2, missing, NaN, -0.0, 5])
    r = union(u, v)
    @test bn(r) == [:k, :s]
    @test isequal(ccol(r, :k), [1.0, 2.0, missing, NaN, 0.0, 5.0])
    @test ccol(r, :s) == ["a", "b", "c", "d", "e", "f"]
    @test ccol(r, :k) isa Vector{um(Float64)} && !signbit(ccol(r, :k)[5])
    r = intersect(u, v)
    @test bn(r) == [:k, :s]
    @test isequal(ccol(r, :k), [2.0, missing, NaN, 0.0]) &&
        ccol(r, :s) == ["b", "c", "d", "e"]
    @test !signbit(ccol(r, :k)[4])
    r = setdiff(u, v)
    @test isequal(ccol(r, :k), [1.0]) && ccol(r, :s) == ["a"]
    r = setdiff(v, u)
    @test bn(r) == [:s, :k] && ccol(r, :s) == ["f"] && isequal(ccol(r, :k), [5.0])
    r = intersect(v, u)
    @test bn(r) == [:s, :k] && ccol(r, :s) == ["b", "c", "d", "e"]
    @test isequal(ccol(r, :k), [2.0, missing, NaN, -0.0]) && signbit(ccol(r, :k)[4])
    @test same_table(u ∪ v, union(u, v)) && same_table(u ∩ v, intersect(u, v))
    # the first occurrence decides the order; x comes first
    @test ccol(union(Table(; a = [3, 1, 3]), Table(; a = [2, 1, 4])), :a) == [3, 1, 2, 4]
    # a row of one input counts once
    a = Table(; a = [1, 1, 2, 2])
    @test ccol(union(a, Table(; a = [2, 2])), :a) == [1, 2]
    @test ccol(intersect(a, Table(; a = [1, 1, 3])), :a) == [1]
    @test ccol(setdiff(a, Table(; a = [3])), :a) == [1, 2]
    @test nrow(setdiff(a, a)) == 0 && nrow(intersect(a, Table(; a = [9]))) == 0
    @test ccol(setdiff(a, Table(; a = [3])), :a) isa Vector{Int}
    # no rows
    e = Table(; a = Int[])
    @test same_table(union(e, e), e) && same_table(intersect(e, e), e)
    @test same_table(setdiff(e, e), e) && same_table(union(a, e), Table(; a = [1, 2]))
    @test same_table(union(e, a), Table(; a = [1, 2]))
    @test same_table(intersect(a, e), e) && same_table(setdiff(e, a), e)
    @test same_table(setdiff(a, e), Table(; a = [1, 2]))
    # one row and a row of several columns
    t1 = Table(; a = [1], b = ["x"])
    @test same_table(union(t1, t1), t1) && same_table(setdiff(t1, t1), Table(;
        a = Int[], b = String[]))
    @test same_table(intersect(t1, Table(; b = ["x"], a = [1])), t1)
    @test nrow(intersect(t1, Table(; b = ["y"], a = [1]))) == 0
    # no columns
    @test same_table(union(Table(), Table()), Table())
    @test same_table(intersect(Table(), Table()), Table())
    @test same_table(setdiff(Table(), Table()), Table())
    # Unicode and spaced names, in another order
    x = Table(; var"unit price" = [1.5, 2.5], 名前 = ["a", "b"])
    y = Table(; 名前 = ["b", "c"], var"unit price" = [2.5, 3.5])
    @test ccol(union(x, y), :名前) == ["a", "b", "c"]
    @test ccol(intersect(x, y), Symbol("unit price")) == [2.5]
    @test bn(setdiff(x, y)) == [Symbol("unit price"), :名前]
    # a second table that is any Tables.jl table
    @test ccol(union(a, (a = [5],)), :a) == [1, 2, 5]
    @test ccol(intersect(a, [(a = 2,), (a = 7,)]), :a) == [2]
end

@testset "set operations: types, panels, groups and errors" begin
    a = Table(; a = [1, 2])
    # the types of the two tables combine as in bind_rows
    r = union(a, Table(; a = [2.5]))
    @test r.a == [1.0, 2.0, 2.5] && r.a isa Vector{Float64}
    r = intersect(a, Table(; a = [2.0, 3.5]))
    @test r.a == [2.0] && r.a isa Vector{Float64}
    r = setdiff(a, Table(; a = Int8[1]))
    @test r.a == [2] && r.a isa Vector{Int}
    r = intersect(a, Table(; a = Union{Missing,Int}[2]))
    @test r.a == [2] && r.a isa Vector{um(Int)}
    r = setdiff(a, Table(; a = Union{Missing,Int}[2]))
    @test r.a == [1] && r.a isa Vector{um(Int)}
    r = union(Table(; s = ["a"]), Table(; s = SubString.(["a", "b"])))
    @test r.s == ["a", "b"] && r.s isa Vector{String}
    r = intersect(Table(; s = SubString.(["a", "b"])), Table(; s = ["b"]))
    @test r.s == ["b"] && r.s isa Vector{String}
    r = union(Table(; m = Missing[missing]), Table(; m = [1]))
    @test isequal(r.m, [missing, 1]) && r.m isa Vector{um(Int)}
    # 1 and 1.0 are one value after the types combine
    @test nrow(union(Table(; a = [1]), Table(; a = [1.0]))) == 1
    # errors
    fix = " Set operations compare whole rows by column name. Give both tables the " *
        "same columns, for example with select or rename."
    @test msg(() -> union(a, Table(; b = [1]))) ==
        "union: the tables have different columns. Got only in table 1: :a; only in " *
        "table 2: :b." * fix
    @test msg(() -> intersect(a, Table(; a = [1], b = [1]))) ==
        "intersect: the tables have different columns. Got only in table 2: :b." * fix
    @test msg(() -> setdiff(Table(; a = [1], c = [1], d = [1]), a)) ==
        "setdiff: the tables have different columns. Got only in table 1: :c, :d." * fix
    @test msg(() -> union(Table(), a)) ==
        "union: the tables have different columns. Got only in table 2: :a." * fix
    @test msg(() -> union(a, Table(; a = ["x"]))) ==
        "union: a column has types that do not combine. Got a holds Int64 in table 1 " *
        "and String in table 2. Numbers combine with numbers and text with text; any " *
        "other mix is an error. Convert the column in one table first, for example " *
        "with mutate."
    @test msg(() -> intersect(Table(; a = [true]), a)) ==
        "intersect: a column has types that do not combine. Got a holds Bool in table " *
        "1 and Int64 in table 2. Numbers combine with numbers and text with text; any " *
        "other mix is an error. Convert the column in one table first, for example " *
        "with mutate."
    @test msg(() -> union(Table(; a = [2^53 + 1]), Table(; a = [0.5]))) ==
        "union: an integer has no exact Float64 value. Got a holds 9007199254740993 " *
        "in table 1. Convert the column to Float64 or to integers yourself. Float64 " *
        "holds every integer up to 2^53."
    @test msg(() -> union(a, 3)) ==
        "union: input is not a Tables.jl table. Got Int64. Pass a NamedTuple of " *
        "vectors, a vector of NamedTuples or another Tables.jl table; collect a " *
        "generator first: Table(collect(x))."
    for f in (union, intersect, setdiff)
        verb = nameof(f)
        @test msg(() -> f(a, a, a)) ==
            "$verb: a set operation takes two tables. Got more than two. " *
            "Chain them: $verb($verb(x, y), z)."
        @test msg(() -> f(a, a, a, a)) == msg(() -> f(a, a, a))
    end
    # panels are used as tables and the result is a plain table
    mk(; kw...) = PanelTable(Table(; kw...); id = :s, time = :t)
    p = mk(s = ["a", "a", "b"], t = [1, 2, 1], v = [1.0, 2.0, 3.0])
    q = mk(s = ["a", "c"], t = [2, 1], v = [2.0, 4.0])
    r = union(p, q)
    @test r isa Table && bn(r) == [:s, :t, :v]
    @test r.s == ["a", "a", "b", "c"] && r.t == [1, 2, 1, 1]
    @test intersect(p, q) isa Table && intersect(p, q).s == ["a"]
    @test setdiff(p, q) isa Table && setdiff(p, q).t == [1, 1]
    @test same_table(union(p, as_table(q)), union(as_table(p), q))
    check_panel_unchanged(x -> union(x, q), p)
    # groups are refused
    g = group_by(Table(; a = [1, 2]), :a)
    gfix = " Call ungroup first, combine, and call group_by again after."
    @test msg(() -> union(g, a)) ==
        "union: the result does not keep the groups. Got table 1 is a grouped table." *
        gfix
    @test msg(() -> intersect(a, g)) ==
        "intersect: the result does not keep the groups. Got table 2 is a grouped " *
        "table." * gfix
    @test msg(() -> setdiff(group_by(p, :s), q)) ==
        "setdiff: the result does not keep the groups. Got table 1 is a grouped " *
        "table." * gfix
    @test same_table(union(ungroup(g), a), a)
    # one table is not a set operation, and has no pipe form
    for (f, verb) in ((union, "union"), (intersect, "intersect"), (setdiff, "setdiff"))
        one = verb * ": a set operation takes two tables. Got one table. Write " *
            verb * "(x, y); set operations have no pipe form."
        @test msg(() -> f(a)) == one
        @test msg(() -> f(g)) == one
        @test msg(() -> f(p)) == one
        @test msg(() -> a |> f(q)) == one
    end
    @test msg(() -> ∪(a)) ==
        "union: a set operation takes two tables. Got one table. Write union(x, y); " *
        "set operations have no pipe form."
    @test msg(() -> ∩(a)) ==
        "intersect: a set operation takes two tables. Got one table. Write " *
        "intersect(x, y); set operations have no pipe form."
    # the functions of Base are unchanged
    @test union([1, 2]) == [1, 2] && intersect(Set([1])) == Set([1])
    @test setdiff([1, 2]) == [1, 2] && union(Set([1])) == Set([1])
    @test union([1, 2], [2, 3]) == [1, 2, 3] && intersect([1, 2], [2]) == [2]
    @test setdiff([1, 2, 3], [2]) == [1, 3]
    @test union(Set([1]), Set([2])) == Set([1, 2]) && union(1:2, 2:3) == [1, 2, 3]
    @test intersect(Set([1, 2]), Set([2])) == Set([2])
    @test setdiff(Set([1, 2]), Set([2])) == Set([1])
    # inputs and results
    x = Table(; a = [1, 2, 2], b = ["p", "q", "q"])
    y = Table(; b = ["q"], a = [2])
    sx, sy = snapshot(x), snapshot(y)
    for f in (union, intersect, setdiff)
        r = f(x, y)
        @test unchanged(x, sx) && unchanged(y, sy)
        check_concrete_eltypes(r)
        @test !any(c -> any(d -> c === d, getfield(x, :columns)), getfield(r, :columns))
        check_input_unchanged(t -> f(t, y), x)
    end
end

@testset "set operations against a reference" begin
    rng = StableRNG(7)
    zs = (0.0, -0.0, NaN, 1.0, missing)
    mkt(n, swap) = begin
        k = Union{Missing,Float64}[rand(rng, zs) for _ in 1:n]
        i = rand(rng, 1:2, n)
        s = [rand(rng, ("a", "b")) for _ in 1:n]
        swap ? Table(; s, i, k) : Table(; k, s, i)
    end
    key(t, j) = Tuple(begin
        x = ccol(t, n)[j]
        x isa AbstractFloat && iszero(x) ? zero(x) : x
    end for n in (:k, :s, :i))
    for _ in 1:150
        x, y = mkt(rand(rng, 0:9), false), mkt(rand(rng, 0:9), rand(rng) < 0.5)
        ykeys = Set(key(y, j) for j in 1:nrow(y))
        want = Dict(:union => Int[], :intersect => Int[], :setdiff => Int[])
        seen = Set{Any}()
        for j in 1:nrow(x)
            key(x, j) in seen && continue
            push!(seen, key(x, j))
            push!(key(x, j) in ykeys ? want[:intersect] : want[:setdiff], j)
            push!(want[:union], j)
        end
        yrows = Int[]
        for j in 1:nrow(y)
            key(y, j) in seen && continue
            push!(seen, key(y, j))
            push!(yrows, j)
        end
        for (f, name) in ((union, :union), (intersect, :intersect), (setdiff, :setdiff))
            r = f(x, y)
            @test bn(r) == [:k, :s, :i]
            for n in (:k, :s, :i)
                w = collect(ccol(x, n)[want[name]])
                name === :union && append!(w, ccol(y, n)[yrows])
                @test isequal(ccol(r, n), w)
            end
        end
    end
end

@testset "combine: function, pipe and macro forms" begin
    a = Table(; x = [1, 2], y = ["p", "q"])
    b = Table(; y = ["r"], z = [2.5], x = [3])
    c = Table(; w = [true, false])
    r = check_forms_agree(bind_rows, a, b)
    @test same_table(r, bind_rows(a, b))
    check_forms_agree(bind_rows, a, b; id = :src)
    check_forms_agree(bind_cols, a, c)
    check_concrete_eltypes(check_forms_agree(bind_rows, a, b; id = :src))
    # a pipe of several verbs
    @test same_table(a |> bind_rows(b) |> bind_cols(Table(; n = [1, 2, 3])) |>
        where(:x => each(>(1))), Table(; x = [2, 3], y = ["q", "r"],
        z = Union{Missing,Float64}[missing, 2.5], n = [2, 3]))
    @check_macro(bind_rows(a, b), @bind_rows(a, b))
    @check_macro(bind_rows(a, b; id = :src), @bind_rows(a, b; id = :src))
    @check_macro(bind_cols(a, c), @bind_cols(a, c))
    # tables and options are values, never columns
    key = :src
    @test same_table(@bind_rows(a, b; id = key), bind_rows(a, b; id = :src))
    mk() = b
    @test same_table(@bind_rows(a, mk()), bind_rows(a, b))
    @test same_table(a |> @bind_rows(mk()), bind_rows(a, b))
    @test @bind_rows(mk(); id = :src) isa Function && @bind_cols(c) isa Function
    @test same_table(@bind_rows(a, b, a), bind_rows(a, b, a))
    @test same_table(@bind_rows(a; second = b, id = :s), bind_rows(a; second = b, id = :s))
    n56 = Table(; n = [5, 6])
    @test same_table(@bind_cols(a, c, n56), bind_cols(a, c, n56))
    @test same_table(@where(@bind_rows(a, b), x > 1),
        where(bind_rows(a, b), :x => each(>(1))))
    @test :bind_rows in TableOps._TABLEFNS && :bind_cols in TableOps._TABLEFNS
    # Base does not export the names, so they cannot clash
    for n in (:bind_rows, :bind_cols)
        @test !Base.isexported(Base, n)
    end
end

@testset "combine: inner functions are type-stable" begin
    t = Table(; a = [1], b = ["x"])
    @test @inferred(TableOps._live(Table[t, Table()])) == [1]
    @test @inferred(TableOps._stacknames(Table[t, t])) == [:a, :b]
    cols = Union{AbstractVector,Nothing}[[1, 2], [3]]
    @test @inferred(TableOps._stackcol(Int, cols, [2, 1], 3)) == [1, 2, 3]
    cols = Union{AbstractVector,Nothing}[[1], nothing, [2.5]]
    r = @inferred TableOps._stackcol(um(Float64), cols, [1, 2, 1], 4)
    @test isequal(r, [1.0, missing, missing, 2.5])
    cols = Union{AbstractVector,Nothing}[SubString.(["a"]), ["b"]]
    @test @inferred(TableOps._stackcol(String, cols, [1, 1], 2)) == ["a", "b"]
    @test @inferred(TableOps._idcol(["1", "x"], [2, 1])) == ["1", "1", "x"]
    r = @inferred TableOps._stack(:bind_rows, Table[t, t], [1, 2], [:a, :b])
    @test r isa Vector{AbstractVector} && r[1] == [1, 1]
    @test @inferred(TableOps._setpick(:union, [1, 2, 1, 3], [1, 2, 4], 2)) == [1, 2, 4]
    @test @inferred(TableOps._setpick(:intersect, [1, 2, 1, 3], [1, 2, 4], 2)) == [1]
    @test @inferred(TableOps._setpick(:setdiff, [1, 2, 1, 3], [1, 2, 4], 2)) == [2]
    @test TableOps._dupstring(["a", "b", "a"]) == "a"
    @test TableOps._dupstring(["a", "b"]) === nothing
    @test @inferred(TableOps._sourceid(:bind_rows, :s, (;))) === :s
end

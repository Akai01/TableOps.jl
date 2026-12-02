using Test, TableOps
isdefined(@__MODULE__, :same_table) || include("checks.jl")

@testset "specs" begin
    S = TableOps._specs
    s = S(:mutate, (), (; c = :a))[1]
    @test (s.name, s.inputs, s.f, s.calls) == (:c, [:a], identity, ())
    s = S(:mutate, (), (; c = :a => sum))[1]
    @test (s.name, s.inputs, s.f, s.calls) == (:c, [:a], sum, ())
    s = S(:mutate, (), (; c = ["a", :b] => (x, y) -> x))[1]
    @test s.inputs == [:a, :b]
    @test S(:mutate, (), (; c = "a" => sum))[1].inputs == [:a]   # String on the left
    s = S(:mutate, (), (; c = :a => each(sqrt)))[1]
    @test s.f isa TableOps.Each && s.f([4, 9]) == [2.0, 3.0] && s.inputs == [:a]
    s = S(:mutate, (), (; c = t -> 1))[1]
    @test s.inputs == Symbol[] && s.f(nothing) == 1
    v = [1, 2, 3]
    c = S(:mutate, (), (; c = "EU", d = v, e = missing))
    @test [x.name for x in c] == [:c, :d, :e]                    # keyword order
    @test all(x -> x.inputs == Symbol[] && x.f isa Returns && x.calls === (), c)
    @test c[1].f(nothing) == "EU" && c[2].f(nothing) === v && ismissing(c[3].f(nothing))
    @test S(:mutate, (), (;)) == []
    # positional, unnamed (allowed for where)
    u = S(:where, (:a => each(>(1)), :flag), (;); allow_unnamed = true)
    @test [x.name for x in u] == [Symbol(""), Symbol("")]
    @test u[2].inputs == [:flag] && u[2].f === identity
    # keyword specs keep their order
    o = S(:mutate, (), (; b = 1, a = 2)); @test [x.name for x in o] == [:b, :a]
    # positional specs come before keyword specs
    @test [x.name for x in S(:where, (:x,), (; b = :y); allow_unnamed = true)] ==
        [Symbol(""), :b]
    @test S(:mutate, (), (; var"unit price" = :a))[1].name == Symbol("unit price")
    @test S(:mutate, (), (; 名前 = 1))[1].name == :名前
    @test eltype(S(:mutate, (), (; c = 1))) == TableOps.ColSpec

    @test msg(() -> S(:mutate, (:a => sum,), (;))) ==
        "mutate: a column specification needs a name. Got :a => sum. " *
        "Write name = :a => sum."
    @test msg(() -> S(:mutate, (:a,), (;))) ==
        "mutate: a column specification needs a name. Got :a. Write name = :a."
    @test msg(() -> S(:where, (5,), (;); allow_unnamed = true)) ==
        "where: not a valid condition. Got 5. Use :flag (a Bool column), " *
        ":col => f, [:a, :b] => f, :col => each(f) or a function of the table " *
        "such as t -> t.x .> 1."
    @test msg(() -> S(:mutate, (5,), (;))) ==
        "mutate: not a valid column specification. Got 5. Use :col, :col => f, " *
        "[:a, :b] => f, :col => each(f), name = :col, name = value or name = t -> …."
    @test msg(() -> S(:mutate, (), (; c = 1 => sum))) ==
        "mutate: the left side of => must be a column name or a non-empty vector " *
        "of names. Got 1. Write :a => f or [:a, :b] => f."
    @test msg(() -> S(:mutate, (), (; c = Symbol[] => sum))) ==
        "mutate: the left side of => must be a column name or a non-empty vector " *
        "of names. Got Symbol[]. Write :a => f or [:a, :b] => f."
    @test msg(() -> S(:mutate, (), (; c = [:a, 1] => sum))) ==
        "mutate: the left side of => must be a column name or a non-empty vector " *
        "of names. Got Any[:a, 1]. Write :a => f or [:a, :b] => f."
    @test msg(() -> S(:mutate, (), (; c = :a => 5))) ==
        "mutate: the right side of => must be a function or each(f). Got 5. " *
        "Write :a => f, where f takes whole columns, " *
        "or :a => each(f) to apply f to each element."
    @test msg(() -> S(:mutate, (), (; c = :a => Float64))) ==
        "mutate: the right side of => must be a function or each(f). Got Float64. " *
        "Write :a => f, where f takes whole columns, " *
        "or :a => each(f) to apply f to each element."
    @test msg(() -> S(:mutate, (:a => each(sqrt),), (;))) ==
        "mutate: a column specification needs a name. Got :a => each(sqrt). " *
        "Write name = :a => each(sqrt)."
    @test msg(() -> S(:mutate, (), (; c = each(sin)))) ==
        "mutate: each(f) needs a column to work on. Got each(f). " *
        "Write :col => each(f)."
    @test msg(() -> S(:mutate, (each(sin),), (;))) ==
        "mutate: each(f) needs a column to work on. Got each(f). " *
        "Write :col => each(f)."
    @test msg(() -> S(:mutate, (), (; c = (1, 2)))) ==
        "mutate: a value must be a single value or a vector. Got (1, 2). " *
        "Pass a vector with one value per row (collect a generator first), " *
        "or wrap the value in a vector: name = [x]."
    @test msg(() -> S(:mutate, (), (; c = [1 2; 3 4]))) ==
        "mutate: a value must be a single value or a vector. Got [1 2; 3 4]. " *
        "Pass a vector with one value per row (collect a generator first), " *
        "or wrap the value in a vector: name = [x]."
    for (bad, shown) in (((a = 1,), "(a = 1,)"), (Set([1]), "Set([1])"),
                         (Dict(:a => 1), "Dict(:a => 1)"))
        @test msg(() -> S(:mutate, (), (; c = bad))) ==
            "mutate: a value must be a single value or a vector. Got $shown. " *
            "Pass a vector with one value per row (collect a generator first), " *
            "or wrap the value in a vector: name = [x]."
    end
    g = (x for x in 1:3)
    @test occursin("a value must be a single value or a vector. Got Base.Generator",
        msg(() -> S(:mutate, (), (; c = g))))
    @test S(:mutate, (), (; c = [(a = 1,)])) isa Vector       # wrapped: fine
    @test msg(() -> S(:mutate, (), (; c = skipmissing([1])))) ==
        "mutate: a value must be a single value or a vector. Got skipmissing([1]). " *
        "Pass a vector with one value per row (collect a generator first), " *
        "or wrap the value in a vector: name = [x]."
    @test occursin("Got ", msg(() -> S(:mutate, (), (; c = zip(1:2, 3:4)))))
    @test occursin("a value must be",
        msg(() -> S(:mutate, (), (; c = Iterators.take(1:5, 2)))))
    @test msg(() -> S(:mutate, (), (; c = Table(; z = [1])))) ==
        "mutate: a value is a whole table. Got " * TableOps._fmt_value(Table(; z = [1])) *
        ". To add one of its columns write name = pull(other, :col); " *
        "to combine tables use a join."
    @test msg(() -> S(:mutate, (), (; c = nothing))) ==
        "mutate: a function returned nothing for c. Got nothing. " *
        "Return a value; use missing for an absent one."
    @test S(:mutate, (), (; c = [(a = 1,), (a = 2,)])) isa Vector
end

@testset "each" begin
    e = each(x -> x + 1)
    @test e([1, 2]) == [2, 3] && eltype(e([1, 2])) == Int
    @test @inferred(e([1, 2])) == [2, 3]
    @test each((x, y) -> x + y)([1, 2], [10.0, 20.0]) == [11.0, 22.0]    # zipped
    @test isequal(each(x -> x * 2)([1, missing]), [2, missing])          # missing in
    @test each(x -> x + 1)(Int[]) == Int[] && eltype(each(x -> x + 1)(Int[])) == Int
    @test !(e isa Function)
    @test repr(each(sqrt)) == "each(sqrt)"
    @test msg(() -> each(5)) ==
        "each: needs a function. Got 5. Write each(f), for example :a => each(round)."
end

@testset "_run" begin
    S = TableOps._specs
    run1(spec, t) = TableOps._run(S(:mutate, (), spec)[1], t, :mutate)
    t = Table(; a = [1, 2, 3], b = [10, 20, 30])
    @test run1((; c = :a), t) === t.a
    @test run1((; c = :a => sum), t) == 6
    @test run1((; c = [:a, :b] => (x, y) -> x .+ y), t) == [11, 22, 33]
    @test run1((; c = :a => each(x -> x * 2)), t) == [2, 4, 6]
    @test run1((; c = t -> nrow(t)), t) == 3
    @test run1((; c = "EU"), t) == "EU"
    @test run1((; c = [7, 8, 9]), Table(; a = [1, 2, 3])) == [7, 8, 9]
    @test run1((; c = :a => sum), Table(; a = Int[])) == 0
    t0 = Table()
    @test run1((; c = 5), t0) == 5
    @test run1((; c = t -> nrow(t)), t0) == 0
    @test msg(() -> run1((; c = :zz => sum), t)) ==
        "mutate: column not found. Got :zz. Available columns: :a, :b."
end

@testset "specs for where (Phase 3)" begin
    S = TableOps._specs
    f = S(:where, (tt -> tt.a .> 1, :a => each(>(1))), (;); allow_unnamed = true)
    @test f[1].inputs == Symbol[] && f[1].f isa Function && f[1].name == Symbol("")
    # mutate keeps the column wording, rejects a function
    @test msg(() -> S(:mutate, (sum,), (;))) ==
        "mutate: not a valid column specification. Got sum. Use :col, :col => f, " *
        "[:a, :b] => f, :col => each(f), name = :col, name = value or name = t -> …."
    empty = NamedTuple{(Symbol(""),)}((1,))
    gave = "a column name cannot be empty. Got Symbol(\"\"). Give the column a name."
    @test msg(() -> S(:mutate, (), empty)) == "mutate: " * gave
    @test msg(() -> S(:where, (), empty)) == "where: " * gave
end

@testset "_RowsFn" begin
    R = TableOps._RowsFn
    t = Table(; g = ["b", "a", "b"], x = [1, 2, 3])
    gt = group_by(t, :g)
    sp(v) = TableOps._specs(:summarize, (), (; n = v))[1]
    s1 = TableOps._specs(:mutate, (), (; c = R(identity)))[1]
    @test TableOps._run(s1, t, :mutate) == 3
    @test TableOps._needed(sp(R(identity)), t) == Symbol[]
    @test summarize(gt; n = R(identity)).n == [1, 2]
    @test summarize(t; n = R(identity)).n == [3]
    @test summarize(Table(; x = Int[]); n = R(identity)).n == [0]
    @test summarize(Table(); n = R(identity)).n == [0]
    @test eltype(summarize(gt; n = R(identity)).n) == Int
    @test summarize(gt; n = R(n -> n * 10)).n == [10, 20]
    @test summarize(gt; n = R(identity)).n == tally(gt).n
    @test mutate(gt; k = R(identity)).k == [2, 1, 2]
    @test mutate(t; k = R(identity)).k == [3, 3, 3]
    @test where(gt, R(n -> n > 1)).x == [1, 3]
    @test where(t, R(n -> n > 5)).x == Int[]
    @test (gt |> summarize(n = R(identity))).n == [1, 2]
    @test where(R(n -> n > 1))(gt) isa GroupedTable
    @test TableOps._calls(R(identity)) == ()
end

@testset "_calls" begin
    f = (x -> x)
    @test TableOps._calls(f) == ()
    @test TableOps._specs(:mutate, (), (; c = :x => sum))[1].calls == ()
    @test TableOps._specs(:mutate, (), (; c = :x))[1].calls == ()
end

@testset "_RowsFn: edge cases" begin
    R = TableOps._RowsFn
    t = Table(; g = ["b", "a", "b"], x = [1, 2, 3])
    gt = group_by(t, :g)
    # a spec with input columns is not the row count
    @test_throws MethodError summarize(gt; n = :x => R(identity))
    @test_throws MethodError mutate(t; n = :x => R(identity))
    # no groups: no rows
    ge = group_by(Table(; g = Int[], x = Int[]), :g)
    r = summarize(ge; n = R(identity))
    @test r.n == Int[] && eltype(r.n) == Int
    @test nrow(mutate(ge; k = R(identity))) == 0
    @test nrow(where(ge, R(n -> n > 1))) == 0
    # no rows and no columns
    for e in (Table(; x = Int[]), Table())
        @test summarize(e; n = R(identity)).n == [0]
        @test nrow(mutate(e; k = R(identity))) == 0
        @test nrow(where(e, R(n -> n > 1))) == 0
    end
    @test where(Table(), R(n -> n > 1)) isa Table
    # one row; one group of three rows
    one = Table(; g = ["a"], x = [7])
    @test summarize(one; n = R(identity)).n == [1]
    @test mutate(one; k = R(identity)).k == [1]
    @test where(one, R(n -> n == 1)).x == [7]
    @test where(one, R(n -> n > 1)).x == Int[]
    g1 = group_by(Table(; g = [1, 1, 1], x = [4, 5, 6]), :g)
    @test summarize(g1; n = R(identity)).n == [3]
    @test mutate(g1; k = R(identity)).k == [3, 3, 3]
    @test where(g1, R(n -> n == 3)).x == [4, 5, 6]
    @test where(g1, R(n -> n > 3)).x == Int[]
    # missing drops every row
    @test where(t, R(n -> missing)).x == Int[]
    @test where(gt, R(n -> missing)).x == Int[]
    # the input is unchanged
    cols = copy(getfield(t, :columns))
    summarize(gt; n = R(identity)); mutate(t; k = R(identity)); where(t, R(n -> n > 1))
    @test all(getfield(t, :columns)[i] === cols[i] for i in eachindex(cols))
    @test t.x == [1, 2, 3] && t.g == ["b", "a", "b"]
    # concrete element types
    @test typeof(summarize(gt; n = R(identity)).n) == Vector{Int}
    @test typeof(mutate(t; k = R(identity)).k) == Vector{Int}
    @test typeof(mutate(gt; k = R(identity)).k) == Vector{Int}
    @test typeof(summarize(gt; n = R(n -> n / 2)).n) == Vector{Float64}
    @test summarize(gt; n = R(n -> n / 2)).n == [0.5, 1.0]
    @test typeof(mutate(t; k = R(n -> n / 2)).k) == Vector{Float64}
    # _summaryvec is declared ::Vector, so @inferred cannot hold
    spec = TableOps._specs(:summarize, (), (; n = R(identity)))[1]
    base, gi = getfield(gt, :parent), getfield(gt, :index)
    sv = TableOps._summaryvec(spec, base, gi, gt)
    @test sv == [1, 2] && typeof(sv) == Vector{Int}
    # errors
    nmsg(v) = "$v: a function returned nothing for k. Got nothing. " *
        "Return a value; use missing for an absent one."
    @test msg(() -> mutate(t; k = R(n -> nothing))) == nmsg("mutate")
    @test msg(() -> mutate(gt; k = R(n -> nothing))) == nmsg("mutate")
    @test msg(() -> summarize(gt; k = R(n -> nothing))) == nmsg("summarize")
    @test msg(() -> summarize(t; k = R(n -> nothing))) == nmsg("summarize")
    gcols = copy(getfield(getfield(gt, :parent), :columns))
    mutate(gt; k = R(identity)); where(gt, R(n -> n > 1))
    @test all(getfield(getfield(gt, :parent), :columns)[i] === gcols[i]
        for i in eachindex(gcols))
    @test typeof(mutate(gt; k = R(n -> n / 2)).k) == Vector{Float64}
    @test msg(() -> where(t, R(n -> [true, false]))) ==
        "where: a condition has the wrong length. Got condition 1 has 2 rows, the " *
        "table has 3. Return one true or false per row, or a single one for every row."
    @test msg(() -> where(gt, R(n -> [true, false]))) ==
        "where: a condition has the wrong length. Got condition 1 has 2 rows, the " *
        "group g = \"a\" has 1. Return one true or false per row, or a single one for " *
        "every row."
end

@testset "_calls of a macro function" begin
    f = TableOps._MacroFn{false}(x -> x, (TableOps._Col(),), (sum, length))
    s = TableOps._specs(:mutate, (), (; c = [:x] => f))[1]
    @test s.calls == (sum, length) && s.f === f && s.inputs == [:x]
    @test TableOps._calls(f) == (sum, length)
end

@testset "a function that ends in ! is refused in every verb" begin
    u = Table(; a = [3.0, 2.0, 1.0], b = [1, 2, 3], g = ["x", "x", "y"])
    keep = copy(getfield(u, :columns)[1])
    bang(v, f) = "$v: $f changes its argument, the input table would change. " *
        "Got $f. Write $(String(f)[1:end-1]) or a function that returns a new vector."
    f!(x, y) = (x .= 0; x)
    @test msg(() -> mutate(u, s = :a => sort!)) == bang(:mutate, :sort!)
    @test msg(() -> mutate(u, s = [:a, :b] => f!)) == bang(:mutate, :f!)
    @test msg(() -> summarize(u, s = :a => sort!)) == bang(:summarize, :sort!)
    @test msg(() -> where(u, :a => sort!)) == bang(:where, :sort!)
    @test msg(() -> where(u, [:a, :b] => f!)) == bang(:where, :f!)
    gt = group_by(u, :g)
    @test msg(() -> mutate(gt, s = :a => sort!)) == bang(:mutate, :sort!)
    @test msg(() -> summarize(gt, s = :a => sort!)) == bang(:summarize, :sort!)
    @test msg(() -> where(gt, :a => sort!)) == bang(:where, :sort!)
    @test getfield(u, :columns)[1] == keep == [3.0, 2.0, 1.0]
    @test mutate(u, s = :a => sort).s == [1.0, 2.0, 3.0]
    @test mutate(gt, s = :a => sort).s == [2.0, 3.0, 1.0]
    @test getfield(u, :columns)[1] == keep
end

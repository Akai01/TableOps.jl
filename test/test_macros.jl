using Test, TableOps
isdefined(@__MODULE__, :same_table) || include("checks.jl")

rw(e; bound = Symbol[]) = (c = TableOps._Ctx(); (TableOps._rw(e, Set{Symbol}(bound), c), c))
body(e; kw...) = first(rw(e; kw...))
bc(f, args...) = Expr(:., GlobalRef(TableOps, f), Expr(:tuple, args...))

@testset "rewriter: operators" begin
    @test body(:(x + 1)) == :(x .+ 1)
    @test body(:(a - b * c / d ^ 2)) == :(a .- b .* c ./ d .^ 2)
    @test body(:(a % 2 + a ÷ 2)) == :(a .% 2 .+ a .÷ 2)
    @test body(:(a + b + c)) == Expr(:call, :.+, :a, :b, :c)
    @test body(:(-x)) == :(.-x)
    @test body(:(!x)) == bc(:_not, :x)
    for (op, dop) in ((:(==), :.==), (:(!=), :.!=), (:≠, :.≠), (:<, :.<), (:(<=), :.<=),
                      (:≤, :.≤), (:>, :.>), (:(>=), :.>=), (:≥, :.≥),
                      (:≈, Symbol(".≈")), (:≉, Symbol(".≉")))
        @test body(Expr(:call, op, :a, :b)) == Expr(:call, dop, :a, :b)
    end
    @test body(:(a && b)) == bc(:_and, :a, :b)
    @test body(:(a || b && c)) == bc(:_or, :a, bc(:_and, :b, :c))
    @test body(:(a & b)) == :(a .& b)
    @test body(:(a | b)) == :(a .| b)
    @test body(:(a ⊻ b)) == Expr(:call, :.⊻, :a, :b)
    @test body(:(a ≈ b)) == :(a .≈ b)
    @test body(:(a ≉ b + 1)) == :(a .≉ b .+ 1)
    @test body(:(a === b)) == :(a === b)
    @test body(:(a !== b)) == :(a !== b)
    # these keep their own meaning
    @test body(:(a \ b)) == :(a \ b)
    @test body(:(a // b)) == :(a // b)
    @test body(:(a << b)) == :(a << b)
    @test body(:(a >> b)) == :(a >> b)
    @test body(:(~a)) == :(~a)
    @test rw(:(a // b))[2].names == [:a, :b]
    @test body(:(a .+ b)) == :(a .+ b)
    @test body(:(a .> 1)) == :(a .> 1)
    @test body(:(a:b)) == :(a:b)
    @test body(:(c ? a : b)) == Expr(:., GlobalRef(Base, :ifelse), Expr(:tuple, :c, :a, :b))
    @test body(:(a in s)) == Expr(:., GlobalRef(Base, :in),
        Expr(:tuple, :a, Expr(:call, GlobalRef(Base, :Ref), :s)))
    @test body(:(a ∈ s)) == body(:(a in s))
    @test body(:(a ∉ s)) == Expr(:., GlobalRef(Base, :∉),
        Expr(:tuple, :a, Expr(:call, GlobalRef(Base, :Ref), :s)))
end

@testset "rewriter: chains" begin
    @test body(:(a < b < c)) == :((a .< b) .& (b .< c))
    @test body(:(a <= b < c <= d)) == :(((a .<= b) .& (b .< c)) .& (c .<= d))
    @test body(:(a == b != c)) == :((a .== b) .& (b .!= c))
    @test body(:(a === b === c)) == Expr(:call, :.&, :(a === b), :(b === c))
    # a middle term that is not a name is computed once
    b = body(:(0 < f(x) < 3))
    @test b == Expr(:let, Expr(:block, Expr(:(=), Symbol("#c2"), :(f(x)))),
                    :((0 .< $(Symbol("#c2"))) .& ($(Symbol("#c2")) .< 3)))
end

@testset "rewriter: names" begin
    b, c = rw(:(a + b * a))
    @test c.names == [:a, :b] && b == :(a .+ b .* a)
    b, c = rw(:(var"unit price" + 1))
    @test c.names == [Symbol("unit price")] && b == :($(Symbol("unit price")) .+ 1)
    b, c = rw(:(missing))
    @test c.names == Symbol[] && b == :missing
    @test rw(:(coalesce.(x, nothing)))[2].names == [:x]
    @test rw(:(x[end] + x[begin]))[2].names == [:x]
    @test body(:(x[end])) == :(x[end])
    # a field is not a column
    b, c = rw(:(a.f + 1))
    @test c.names == [:a] && b == :(a.f .+ 1)
    @test rw(:(Base.sum(x)))[2].names == [:x]
    @test rw(:(Statistics.mean(x)))[2].names == [:x]
    @test rw(5)[1] == 5 && rw("s")[1] == "s" && rw(5)[2].names == Symbol[]
end

@testset "rewriter: forced columns, holes, n()" begin
    b, c = rw(:(:a + a))
    @test c.names == [:a] && c.forced == [:a]
    @test b == Expr(:call, :.+, Symbol("a#col"), :a)
    b, c = rw(Meta.parse("x + \$k + \$(f(y))"))
    @test c.holes == [:k, :(f(y))] && c.names == [:x]
    @test b == Expr(:call, :.+, :x, Symbol("#v1"), Symbol("#v2"))
    b, c = rw(:(sum(x) / n()))
    @test c.usesn && b == :(sum(x) ./ $(Symbol("#n")))
    @test !rw(:(x + 1))[2].usesn
    # a local called n is not the row count
    @test !rw(:(n() + 1); bound = [:n])[2].usesn
    @test !rw(:(n(x)))[2].usesn
    @test rw(:(:a))[1] == Symbol("a#col")
    @test rw(QuoteNode(5))[1] == QuoteNode(5)
    @test rw(:(x == :(a + b)))[2].names == [:x]
end

@testset "rewriter: calls are recorded, not rewritten" begin
    b, c = rw(:(sum(x) + log.(y) + Base.abs.(z) + myfun(x, 2)))
    @test c.calls == [:sum, :log, :(Base.abs), :myfun]
    @test b == Expr(:call, :.+, :(sum(x)), :(log.(y)), :(Base.abs.(z)), :(myfun(x, 2)))
    @test rw(:(a .+ b))[2].calls == Any[]
    @test rw(:(a === b))[2].calls == Any[]
    @test rw(:(-x))[2].calls == Any[]
    @test rw(:(f(g(x))))[2].calls == [:f, :g]
    # a call of a name bound inside is not a call of a function
    @test rw(:(map(f -> f(1), x)))[2].calls == [:map]
    @test rw(:(round.(x; digits = 2)))[2].names == [:x]
    @test body(:(round.(x; digits = 2))) == :(round.(x; digits = 2))
    @test body(:(round(x; digits = d))) == :(round(x; digits = d))
    @test rw(:(round(x, digits = d)))[2].names == [:x, :d]
    # a path is a call only if its root is free; no repeats
    @test rw(:(map(o -> o.fn(1), x)))[2].calls == [:map]
    @test rw(:(t.fn(x)))[2].calls == [:(t.fn)]
    @test rw(:(t.fn(x)); bound = [:t])[2].calls == Any[]
    @test rw(:(sum(x) / sum(y)))[2].calls == [:sum]
    @test rw(:(sum(x) + log.(y) + sum(y) + log.(x)))[2].calls == [:sum, :log]
    @test rw(:(ismissing(x) + ismissing(y) + isapprox(x, y)))[2].calls ==
        [:ismissing, :isapprox]
    @test rw(:((+).(a, b)))[2].calls == Any[]
end

@testset "rewriter: bound names" begin
    b, c = rw(:(map(v -> v + y, x)))
    @test c.names == [:y, :x]
    @test Base.remove_linenums!(b) == Base.remove_linenums!(:(map(v -> v + y, x)))
    @test rw(:(map((v, w) -> v + w + y, x)))[2].names == [:y, :x]
    @test rw(:(map(((v, w),) -> v + w, x)))[2].names == [:x]
    # inside a lambda, operators keep Julia's meaning
    # but the names are still read
    @test body(:(map(v -> v^2, x))) == :(map(v -> v^2, x))
    @test body(:(map(v -> v == [1, 2], x))) == :(map(v -> v == [1, 2], x))
    @test body(:(map(v -> !v && v | y, x))) == :(map(v -> !v && v | y, x))
    @test Base.remove_linenums!(body(:(map(v -> 0 < v < 3 ? v ∈ y : "s$v", x)))) ==
        Base.remove_linenums!(:(map(v -> 0 < v < 3 ? v ∈ y : "s$v", x)))
    @test body(:([v + 1 for v in x if v > z])) == :([v + 1 for v in x if v > z])
    @test body(:(sum(v * 2 for v in x))) == :(sum(v * 2 for v in x))
    @test body(:(x + map(v -> v + 1, x))) == :(x .+ map(v -> v + 1, x))
    @test body(:(map(v -> v + 1, x) .+ y * 2)) == :(map(v -> v + 1, x) .+ y .* 2)
    b, c = rw(:(map(x) do v; v + y; end))
    @test c.names == [:x, :y]
    @test Base.remove_linenums!(b) == Base.remove_linenums!(:(map(x) do v; v + y; end))
    @test body(:(map(v -> v + 1, x) |> f)) == :(map(v -> v + 1, x) |> f)
    @test rw(:(map(v -> v + y, x)))[2].calls == [:map]
    @test rw(:(map(v -> v in y, x)))[2].calls == [:map]
    @test rw(:([v * 2 for v in x]))[2].names == [:x]
    @test rw(:([v * y for v in x if v > z]))[2].names == [:x, :z, :y]
    @test rw(:((v + w for v in x, w in y)))[2].names == [:x, :y]
    @test rw(:(let a = x; a + y end))[2].names == [:x, :y]
    @test rw(:(let a = 1, b = a; a + b + y end))[2].names == [:y]
    @test rw(:(begin t = x + 1; t * y end))[2].names == [:x, :y]
    # a name used before the assignment is still a column
    @test rw(:(begin q = t + 1; t end))[2].names == [:t]
    @test rw(:(f(x; k = 2)))[2].names == [:x]
    @test rw(:((a = 1, b = x)))[2].names == [:x]
    @test rw(:(x + y); bound = [:y])[2].names == [:x]
    @test rw(:(Vector{Int}(x)))[2].names == [:x]
    # a macro call inside an expression is walked as code
    b, c = rw(:(@. x + y))
    @test c.names == [:x, :y] && b.head === :macrocall && b.args[3] == :(x .+ y)
    @test rw(:(x == :(a + b)))[1].args[3] == Expr(:quote, :(a + b))
end

@testset "rewriter: whole-column predicates (checked calls)" begin
    T = GlobalRef(TableOps, :_trapcall)
    tc(f, text, fix, args...; verb = :macro) =
        Expr(:call, T, QuoteNode(verb), f, text, fix, args...)
    @test body(:(ismissing(x))) == tc(:ismissing, "ismissing(x)", "ismissing.(x)", :x)
    @test body(:(isnothing(x))) == tc(:isnothing, "isnothing(x)", "isnothing.(x)", :x)
    @test body(:(ismissing(:x))) ==
        tc(:ismissing, "ismissing(:x)", "ismissing.(:x)", Symbol("x#col"))
    # any argument is checked when the code runs
    @test body(:(ismissing(x + 1))) ==
        tc(:ismissing, "ismissing(x + 1)", "ismissing.(x + 1)", :(x .+ 1))
    @test body(:(ismissing(sum(x)))) ==
        tc(:ismissing, "ismissing(sum(x))", "ismissing.(sum(x))", :(sum(x)))
    @test body(:(Base.isapprox(x, y))) == tc(:(Base.isapprox), "Base.isapprox(x, y)",
        "Base.isapprox.(x, y)", :x, :y)
    @test body(:(isapprox(x - y, 0; atol = 1))) ==
        Expr(:call, T, Expr(:parameters, Expr(:kw, :atol, 1)), QuoteNode(:macro), :isapprox,
             "isapprox(x - y, 0; atol = 1)", "isapprox.(x - y, 0; atol = 1)", :(x .- y), 0)
    @test body(:(isapprox(x, 1, atol = t))) ==
        Expr(:call, T, Expr(:parameters, Expr(:kw, :atol, :t)), QuoteNode(:macro),
             :isapprox, "isapprox(x, 1, atol = t)", "isapprox.(x, 1, atol = t)", :x, 1)
    @test body(:(x isa Int)) == tc(:isa, "x isa Int", "isa.(x, Int)", :x, :Int)
    # === and !== with missing or nothing on either side
    eq, ne = GlobalRef(Base, :(===)), GlobalRef(Base, :(!==))
    @test body(:(x === missing)) == tc(eq, "x === missing", "ismissing.(x)", :x, :missing)
    @test body(:(missing === x)) == tc(eq, "missing === x", "ismissing.(x)", :missing, :x)
    @test body(:(x === nothing)) == tc(eq, "x === nothing", "isnothing.(x)", :x, :nothing)
    @test body(:(x !== missing)) ==
        tc(ne, "x !== missing", ".!ismissing.(x)", :x, :missing)
    @test body(:(nothing !== x)) ==
        tc(ne, "nothing !== x", ".!isnothing.(x)", :nothing, :x)
    @test body(:(x + 1 === missing)) ==
        tc(eq, "x + 1 === missing", "ismissing.(x + 1)", :(x .+ 1), :missing)
    @test body(:(x === y)) == :(x === y)
    @test body(:(missing === nothing)) == :(missing === nothing)
    @test body(:(x == missing)) == :(x .== missing)
    # names, calls, and the verb the error names
    b, c = rw(:(ismissing(x) + y))
    @test c.names == [:x, :y] && c.calls == [:ismissing]
    @test rw(:(Base.isapprox(x, y)))[2].calls == [:(Base.isapprox)]
    @test rw(:(x === missing))[2].calls == Any[]
    c = TableOps._Ctx(Symbol("@where"))
    @test TableOps._rw(:(ismissing(x)), Set{Symbol}(), c).args[2] == QuoteNode(:where)
    # nested in other expressions
    @test body(:(!ismissing(x) && y > 1)) == bc(:_and,
        bc(:_not, tc(:ismissing, "ismissing(x)", "ismissing.(x)", :x)), :(y .> 1))
    @test body(:(ismissing(x) ? 0 : y)) == Expr(:., GlobalRef(Base, :ifelse), Expr(:tuple,
        tc(:ismissing, "ismissing(x)", "ismissing.(x)", :x), 0, :y))
    # not rewritten: dotted, other arity, bound head, lambda
    @test body(:(ismissing.(x))) == :(ismissing.(x))
    @test body(:(isequal.(x, 1))) == :(isequal.(x, 1))
    @test body(:(ismissing(x, y))) == :(ismissing(x, y))
    @test body(:(isequal(x))) == :(isequal(x))
    @test body(:(isapprox(x))) == :(isapprox(x))
    @test body(:(ismissing(x)); bound = [:ismissing]) == :(ismissing(x))
    @test body(:(Base.ismissing(x)); bound = [:Base]) == :(Base.ismissing(x))
    @test body(:(MyMod.ismissing(x))) == :(MyMod.ismissing(x))
    @test Base.remove_linenums!(body(:(map(v -> ismissing(v), x)))) ==
        Base.remove_linenums!(:(map(v -> ismissing(v), x)))
    @test Base.remove_linenums!(body(:([ismissing(x) for v in y]))) ==
        Base.remove_linenums!(:([ismissing(x) for v in y]))
    @test Base.remove_linenums!(body(:(map(y) do v; v === missing; end))) ==
        Base.remove_linenums!(:(map(y) do v; v === missing; end))
    @test body(:(x ≈ y)) == :(x .≈ y)
    # every Base function that tests one value
    one = (:ismissing, :isnothing, :iszero, :isreal, :isunordered, :isascii, :ispath,
           :isfile, :isdir, :islink, :isfifo, :issocket, :isblockdev, :ischardev, :ismount,
           :issetuid, :issetgid, :issticky, :isbits, :isimmutable, :ismutable,
           :isabstracttype, :isbitstype, :isconcretetype, :isdispatchtuple,
           :ismutabletype, :isprimitivetype, :isstructtype)
    for f in one
        @test body(Expr(:call, f, :x)) == tc(f, "$f(x)", "$f.(x)", :x)
        @test body(Expr(:call, f, :x, :y)) == Expr(:call, f, :x, :y)
        b = Expr(:., :Base, QuoteNode(f))
        @test body(Expr(:call, b, :x)) == tc(b, "Base.$f(x)", "Base.$f.(x)", :x)
        @test body(Expr(:call, f, :x); bound = [f]) == Expr(:call, f, :x)
        @test body(Expr(:->, :v, Expr(:call, f, :v))) == Expr(:->, :v, Expr(:call, f, :v))
    end
    for f in (:isequal, :isless, :isapprox)
        @test body(Expr(:call, f, :x, 1)) == tc(f, "$f(x, 1)", "$f.(x, 1)", :x, 1)
        @test body(Expr(:call, f, 1, :x)) == tc(f, "$f(1, x)", "$f.(1, x)", 1, :x)
        @test body(Expr(:call, f, :x, :y)) == tc(f, "$f(x, y)", "$f.(x, y)", :x, :y)
        @test body(Expr(:call, f, :x)) == Expr(:call, f, :x)
        @test body(Expr(:., f, Expr(:tuple, :x, 1))) == Expr(:., f, Expr(:tuple, :x, 1))
    end
    # variadic and key-position functions
    for (f, args) in ((:coalesce, (:x, 0)), (:something, (:x, 0)), (:cmp, (:x, :y)),
                      (:string, (:x,)), (:repr, (:x,)), (:string, (:x, :y)),
                      (:coalesce, (:x,)))
        a = collect(Any, args)
        text = "$f(" * join(a, ", ") * ")"
        fix = "$f.(" * join(a, ", ") * ")"
        @test body(Expr(:call, f, a...)) == tc(f, text, fix, a...)
        @test body(Expr(:call, f, a...); bound = [f]) == Expr(:call, f, a...)
        @test body(Expr(:., f, Expr(:tuple, a...))) == Expr(:., f, Expr(:tuple, a...))
    end
    @test body(:(cmp(x))) == :(cmp(x))
    @test body(:(get(d, x, 0))) == tc(:get, "get(d, x, 0)", "get.(Ref(d), x, 0)", :d, :x, 0)
    @test body(:(haskey(d, x))) == tc(:haskey, "haskey(d, x)", "haskey.(Ref(d), x)", :d, :x)
    @test body(:(Base.haskey(d, x))) ==
        tc(:(Base.haskey), "Base.haskey(d, x)", "Base.haskey.(Ref(d), x)", :d, :x)
    @test body(:(get(d))) == :(get(d))
    @test body(:(haskey(d))) == :(haskey(d))
    @test body(:(replace(x, missing => 0))) == :(replace(x, missing => 0))
    # max, min, minmax and clamp compare whole vectors (C1)
    for f in (:max, :min)
        @test body(Expr(:call, f, :x, :y)) == tc(f, "$f(x, y)", "$f.(x, y)", :x, :y)
        @test body(Expr(:call, f, :x, :y, 1)) ==
            tc(f, "$f(x, y, 1)", "$f.(x, y, 1)", :x, :y, 1)
        @test body(Expr(:call, f, :x)) == Expr(:call, f, :x)
    end
    @test body(:(minmax(x, y))) == tc(:minmax, "minmax(x, y)", "minmax.(x, y)", :x, :y)
    @test body(:(minmax(x))) == :(minmax(x))
    @test body(:(clamp(x, 0, 10))) ==
        tc(:clamp, "clamp(x, 0, 10)", "clamp.(x, 0, 10)", :x, 0, 10)
    @test body(:(clamp(x, 0))) == :(clamp(x, 0))
    @test body(:(clamp(x))) == :(clamp(x))
    @test body(:(max(sum(x), 0))) ==
        tc(:max, "max(sum(x), 0)", "max.(sum(x), 0)", :(sum(x)), 0)
    @test body(:(Base.max(x, y))) ==
        tc(:(Base.max), "Base.max(x, y)", "Base.max.(x, y)", :x, :y)
    @test body(:(max.(x, y))) == :(max.(x, y))
    @test body(:(max(x, y)); bound = [:max]) == :(max(x, y))
    # questions about the whole column are not checked
    for f in (:isempty, :issorted, :isperm, :allunique, :isdisjoint, :issetequal,
              :issubset, :isassigned, :isdefined, :all, :any)
        @test body(Expr(:call, f, :x)) == Expr(:call, f, :x)
        @test body(Expr(:call, f, :x, :y)) == Expr(:call, f, :x, :y)
    end
    for op in (:∋, :∌, :⊆, :⊇, :⊈, :⊉, :⊊, :⊋)
        e = Expr(:call, op, :x, :y)
        @test body(e) == e
    end
    # a vector is a MethodError for these anyway
    for f in (:isnan, :isfinite, :isodd, :iseven, :isinteger, :isone, :isinf)
        @test body(Expr(:call, f, :x)) == Expr(:call, f, :x)
    end
end

@testset "rewriter: if, string" begin
    @test body(:(if a; b; elseif c; d; else e; end)).head === :.
    b, c = rw(:("id_$(x)_$k"))
    @test c.names == [:x, :k]
    @test b == Expr(:., GlobalRef(Base, :string), Expr(:tuple, "id_", :x, "_", :k))
    @test body(:("plain")) == "plain"
end

@testset "rewriter: errors" begin
    for e in (:(for i in x; i; end), :(while x; end), :(function f(a) a end),
              :(x -> (for i in 1:2; end)))
        @test_throws ArgumentError rw(e)
    end
    @test msg(() -> rw(:(for i in x; i; end))) ==
        "macro: a for statement is not supported in an expression. Got for. " *
        "Use a comprehension or a function, or compute the value before the macro " *
        "and write \$name."
end

@testset "rewriter: errors of statements and definitions" begin
    fix = "Use a comprehension or a function, or compute the value before the macro " *
          "and write \$name."
    for (e, h) in ((:(while x; end), "while"), (:(function f(a) a end), "function"),
                   (:(macro m(x) x end), "macro"), (:(struct S end), "struct"),
                   (:(module M end), "module"), (Expr(:toplevel, :x), "toplevel"))
        @test msg(() -> rw(e)) ==
            "macro: a $h statement is not supported in an expression. Got $h. $fix"
    end
    for (e, got) in ((:(g(v) = v + 1), "g(v)"), (:(g(v) where T = v), "g(v) where T"),
                     (:(g(v)::Int = v), "g(v)::Int"))
        for ee in (e, Expr(:block, e, :x), Expr(:let, Expr(:block, e), :x))
            @test msg(() -> rw(ee)) ==
                "macro: a function definition is not supported in an expression. " *
                "Got $got. $fix"
        end
    end
    # a variable and a lambda are not definitions
    @test rw(:(begin g = v -> v + 1; g(x) end))[2].names == [:x]
    # inside a lambda an if is plain Julia
    @test rw(:(map(v -> (if v; 1; end), x)))[2].names == [:x]
end

@testset "rewriter: if without else" begin
    wat = "macro: an if without an else is not supported in an expression. Got if. " *
          "Write c ? a : b, with a value for both cases."
    @test msg(() -> rw(:(if a; b; end))) == wat
    @test msg(() -> rw(:(if a; b; elseif c; d; end))) == wat
    @test msg(() -> rw(:(x + (if a; b; end)))) == wat
    @test body(:(if a; b; else c; end)).head === :.
end

@testset "rewriter: && || ! are three-valued helpers" begin
    msgb(op, v) = "$op: a condition must be Bool or missing. Got $(repr(v)) of type " *
                  "$(typeof(v)). Use a Bool condition such as x .> 0."
    vals = (true, false, missing)
    for a in vals, b in vals
        @test isequal(TableOps._and(a, b), a & b)
        @test isequal(TableOps._or(a, b), a | b)
    end
    for a in vals
        @test isequal(TableOps._not(a), !a)
    end
    @test msg(() -> TableOps._and(2, true)) == msgb("&&", 2)
    @test msg(() -> TableOps._and(true, 1.5)) == msgb("&&", 1.5)
    @test msg(() -> TableOps._or(missing, "a")) == msgb("||", "a")
    @test msg(() -> TableOps._or(0, false)) == msgb("||", 0)
    @test msg(() -> TableOps._not(1)) == msgb("!", 1)
    @test msg(() -> TableOps._and.([1, 2], [1, 0])) == msgb("&&", 1)
    @test TableOps._and.([true, false, missing], true) |> isequal([true, false, missing])
    @test isequal(TableOps._or.([true, false, missing], [false, false, false]),
                  [true, false, missing])
    @test isequal(TableOps._not.([true, missing]), [false, missing])
    U = Union{Missing,Bool}
    for (f, n) in ((TableOps._and, 2), (TableOps._or, 2), (TableOps._not, 1))
        @test Base.return_types(f, ntuple(_ -> Bool, n)) == [Bool]
        @test Base.return_types(f, ntuple(_ -> U, n)) == [U]
    end
    @test @inferred(TableOps._and(true, false)) === false
    @test @inferred(TableOps._not(true)) === false
    v = U[true, missing, false]
    @test eltype(TableOps._and.(v, v)) == U && eltype(TableOps._or.(v, v)) == U
    @test eltype(TableOps._not.(v)) == U
    @test @inferred(broadcast(TableOps._and, [true, false], [true, true])) == [true, false]
    @test @inferred(broadcast(TableOps._not, [true, false])) == [false, true]
end

@testset "rewriter: @. switches the checked calls off" begin
    b, c = rw(:(@. ismissing(x)))
    @test b.args[3] == :(ismissing(x)) && c.names == [:x] && c.calls == [:ismissing]
    @test rw(:(@__dot__ isapprox(x, y)))[1].args[3] == :(isapprox(x, y))
    @test rw(:(@. x === missing))[1].args[3] == :(x === missing)
    @test rw(:(@. coalesce(x, 0) + y))[1].args[3] == :(coalesce(x, 0) .+ y)
    # the switch ends with the macro call
    e = body(:((@. ismissing(x)) + ismissing(y)))
    @test e.args[3].args[1] === GlobalRef(TableOps, :_trapcall)
    @test e.args[2].args[3] == :(ismissing(x))
    @test body(:(@. ismissing(x))).args[1] == Symbol("@__dot__")
end

@testset "rewriter: _trapcall" begin
    wc(got, fix, verb = "where") = "$verb: a test on a whole column gives one value, " *
        "not one per row. Got $got. Write $fix to test each value."
    tc = TableOps._trapcall
    @test msg(() -> tc(:where, ismissing, "ismissing(x)", "ismissing.(x)", [1, missing])) ==
        wc("ismissing(x)", "ismissing.(x)")
    @test msg(() -> tc(:mutate, isapprox, "isapprox(x, 1)", "isapprox.(x, 1)", [1.0], 1)) ==
        wc("isapprox(x, 1)", "isapprox.(x, 1)", "mutate")
    @test msg(() -> tc(:mutate, isapprox, "isapprox(1, x)", "isapprox.(1, x)", 1, [1.0])) ==
        wc("isapprox(1, x)", "isapprox.(1, x)", "mutate")
    @test msg(() -> tc(:mutate, coalesce, "coalesce(x, 0)", "coalesce.(x, 0)", [1], 0)) ==
        wc("coalesce(x, 0)", "coalesce.(x, 0)", "mutate")
    @test msg(() -> tc(:mutate, string, "string(x)", "string.(x)", 1:2)) ==
        wc("string(x)", "string.(x)", "mutate")
    d = Dict(1 => 2)
    @test msg(() -> tc(:mutate, get, "get(d, x, 0)", "get.(Ref(d), x, 0)", d, [1, 3], 0)) ==
        wc("get(d, x, 0)", "get.(Ref(d), x, 0)", "mutate")
    @test msg(() -> tc(:mutate, haskey, "haskey(d, x)", "haskey.(Ref(d), x)", d, [1])) ==
        wc("haskey(d, x)", "haskey.(Ref(d), x)", "mutate")
    # a scalar passes, keywords go on, get takes the key
    @test tc(:where, ismissing, "t", "f", missing) === true
    @test tc(:where, isapprox, "t", "f", 1.0, 1.1; atol = 0.2) === true
    @test tc(:where, isapprox, "t", "f", 1.0, 1.1; atol = 0.01) === false
    @test tc(:where, coalesce, "t", "f", missing, 0) === 0
    @test tc(:where, string, "t", "f", 1, "a") == "1a"
    @test tc(:where, get, "t", "f", d, 1, 0) == 2
    @test tc(:where, get, "t", "f", [5, 6], 2, 0) == 6
    @test tc(:where, haskey, "t", "f", d, 3) === false
    @test tc(:where, ===, "t", "f", 1, missing) === false
    @test msg(() -> tc(:where, ===, "x === missing", "ismissing.(x)", [1], missing)) ==
        wc("x === missing", "ismissing.(x)")
    @test @inferred(tc(:where, ismissing, "t", "f", 1)) === false
    @test @inferred(tc(:where, isapprox, "t", "f", 1.0, 1.1; atol = 0.2)) === true
    @test @inferred(tc(:where, coalesce, "t", "f", 1, 0)) === 1
    @test @inferred(tc(:where, get, "t", "f", d, 1, 0)) === 2
    @test @inferred(tc(:where, haskey, "t", "f", d, 1)) === true
    @test @inferred(tc(:where, ===, "t", "f", 1, missing)) === false
end

@testset "rewriter: more shapes" begin
    # $ inside a lambda is a hole
    b, c = rw(Meta.parse("map(v -> v + \$k, x)"))
    @test c.holes == [:k] && c.names == [:x]
    @test Base.remove_linenums!(b) ==
        Base.remove_linenums!(:(map(v -> v + $(Symbol("#v1")), x)))
    # let shadows after the binding, not in its own right side
    b, c = rw(:(let x = x + 1; x * y end))
    @test c.names == [:x, :y]
    @test Base.remove_linenums!(b) ==
        Expr(:let, Expr(:block, Expr(:(=), :x, :(x .+ 1))), Expr(:block, :(x .* y)))
    @test rw(:(let x = 1; x * y end))[2].names == [:y]
    # a do block with a tuple parameter
    @test rw(:(map(x) do (a, b); a + b + y; end))[2].names == [:x, :y]
    # a flattened generator
    @test rw(:((a + b for a in x for b in y)))[2].names == [:x, :y]
    @test rw(:([a * b for a in x, b in y if a > z]))[2].names == [:x, :y, :z]
    # a typed comprehension: the type is read like any name
    @test rw(:(Int[v + 1 for v in x]))[2].names == [:Int, :x]
    # a type annotation: the type is read like any name
    @test rw(:((x::Int) + 1))[2].names == [:x, :Int]
    # an index
    @test body(:(x[i + 1])) == :(x[i .+ 1])
    @test rw(:(x[i + 1]))[2].names == [:x, :i]
    @test body(:(x[end - 1])) == :(x[end .- 1])
    @test rw(:(x[end - 1]))[2].names == [:x]
    # a chain around a lambda keeps the && of the lambda
    b, c = rw(:(0 < map(v -> v && w, x) < 3))
    @test c.names == [:w, :x]
    @test b.head === :let && Base.remove_linenums!(b.args[1].args[1].args[2]) ==
        Base.remove_linenums!(:(map(v -> v && w, x)))
    # the input is not changed
    for e in (:(a + b * (c ? d : e) && !f), :(0 < f(x) < 3), :(ismissing(x) || y),
              :(map(v -> v + y, x) .+ [a * b for a in z]), :(let a = x; a + y end),
              :(begin q = x; q + 1 end), :("s$x"), :(a in s), :(@. x + isapprox(y, 2)),
              :(isapprox(x, 1; atol = t)), :(x === missing))
        e0 = deepcopy(e)
        rw(e)
        @test e == e0
    end
end

# Evaluates the rewritten expression with the variables.
rwval(src; vars...) = Core.eval(@__MODULE__, Expr(:let,
    Expr(:block, [Expr(:(=), k, QuoteNode(v)) for (k, v) in vars]...),
    body(Meta.parse(src))))
const _evals = Ref(0)
twice(v) = (_evals[] += 1; v)

@testset "rewriter: C1 run time" begin
    wc(got, fix, verb = "mutate") = "$verb: a test on a whole column gives one value, " *
        "not one per row. Got $got. Write $fix to test each value."
    tc = TableOps._trapcall
    @test msg(() -> tc(:mutate, max, "max(x, y)", "max.(x, y)", [1, 5], [2, 3])) ==
        wc("max(x, y)", "max.(x, y)")
    @test msg(() -> tc(:mutate, min, "min(x, 0)", "min.(x, 0)", [1, 5], 0)) ==
        wc("min(x, 0)", "min.(x, 0)")
    @test msg(() -> tc(:mutate, clamp, "clamp(x, 0, 3)", "clamp.(x, 0, 3)",
                       [1, 5], 0, 3)) ==
        wc("clamp(x, 0, 3)", "clamp.(x, 0, 3)")
    @test msg(() -> tc(:mutate, minmax, "minmax(x, y)", "minmax.(x, y)", [1], [2])) ==
        wc("minmax(x, y)", "minmax.(x, y)")
    @test tc(:mutate, max, "t", "f", 6, 0) === 6
    @test tc(:mutate, clamp, "t", "f", 5, 0, 3) === 3
    @test @inferred(tc(:mutate, max, "t", "f", 6, 0)) === 6
    @test rwval("max(sum(x), 0)"; x = [1, 2, 3]) === 6
    @test rwval("max.(x, y)"; x = [1, 5], y = [2, 3]) == [2, 5]
end

@testset "rewriter: \$ inside @." begin
    b, c = rw(Meta.parse("@. \$sum(x) + y"))
    @test c.holes == [:sum] && c.names == [:x, :y]
    @test b.args[3] == Expr(:call, :.+, Expr(:call, Expr(:$, Symbol("#v1")), :x), :y)
    @test rw(Meta.parse("sum(\$s)"))[1] == :(sum($(Symbol("#v1"))))
    @test rw(Meta.parse("@. \$s + x"))[1].args[3] == :($(Expr(:$, Symbol("#v1"))) .+ x)
    @test rw(Meta.parse("(@. \$s + x) + \$k"))[1].args[3] == Symbol("#v2")
    x, y = [1, 2, 3], [10, 20, 30]
    @test Core.eval(@__MODULE__, Expr(:let,
        Expr(:block, Expr(:(=), Symbol("#v1"), sum), Expr(:(=), :x, x), Expr(:(=), :y, y)),
        body(Meta.parse("@. \$sum(x) + y")))) == (@. $sum(x) + y)
end

@testset "rewriter: mixed comparison chains" begin
    tc(f, text, fix, args...) = Expr(:call, GlobalRef(TableOps, :_trapcall),
        QuoteNode(:macro), f, text, fix, args...)
    ref(x) = Expr(:call, GlobalRef(Base, :Ref), x)
    @test body(:(x == y in s)) == Expr(:call, :.&, :(x .== y),
        Expr(:., GlobalRef(Base, :in), Expr(:tuple, :y, ref(:s))))
    @test body(:(a .< b < c)) == Expr(:call, :.&, :(a .< b), :(b .< c))
    @test body(:(x ∈ s ⊆ t)) == Expr(:call, :.&,
        Expr(:., GlobalRef(Base, :in), Expr(:tuple, :x, ref(:s))), :(s ⊆ t))
    @test body(:(x ∉ s == t)) == Expr(:call, :.&,
        Expr(:., GlobalRef(Base, :∉), Expr(:tuple, :x, ref(:s))), :(s .== t))
    @test body(:(0 < x === y)) == Expr(:call, :.&, :(0 .< x), :(x === y))
    @test body(:(0 < x === missing)) == Expr(:call, :.&, :(0 .< x),
        tc(GlobalRef(Base, :(===)), "x === missing", "ismissing.(x)", :x, :missing))
    @test body(:(0 < x !== nothing)) == Expr(:call, :.&, :(0 .< x),
        tc(GlobalRef(Base, :(!==)), "x !== nothing", ".!isnothing.(x)", :x, :nothing))
    # a middle term is still computed once
    b = body(:(x == twice(y) in s))
    @test b.head === :let && length(b.args[1].args) == 1
    _evals[] = 0
    @test rwval("x == twice(y) in s"; x = [1, 2, 3], y = [1, 2, 0], s = [1, 3]) ==
        [true, false, false]
    @test _evals[] == 1
    # evaluated against hand-computed results
    @test rwval("x == y in s"; x = [1, 2, 3], y = [1, 2, 0], s = [1, 3]) ==
        [true, false, false]
    @test rwval("a .< b < c"; a = [1, 5, 2], b = [2, 3, 4], c = [3, 4, 3]) ==
        [true, false, false]
    v = [1, -1, 2]
    @test rwval("0 < x === y"; x = v, y = v) == [true, false, true]
    @test rwval("0 < x === y"; x = v, y = copy(v)) == [false, false, false]
    @test rwval("x ∈ s ⊆ t"; x = [1, 2, 3], s = [1, 2], t = [1, 2, 3, 4]) ==
        [true, true, false]
    @test rwval("x ∈ s ⊆ t"; x = [1, 2, 3], s = [1, 2], t = [1, 3]) ==
        [false, false, false]
    @test msg(() -> rwval("0 < x === missing"; x = [1, 2])) ==
        "macro: a test on a whole column gives one value, not one per row. " *
        "Got x === missing. Write ismissing.(x) to test each value."
    # inside a lambda a chain is Julia's own
    @test Base.remove_linenums!(body(:(map(v -> x == v in s, y)))) ==
        Base.remove_linenums!(:(map(v -> x == v in s, y)))
end

@testset "rewriter: ≡ and ≢ are === and !==" begin
    tc(f, text, fix, args...) = Expr(:call, GlobalRef(TableOps, :_trapcall),
        QuoteNode(:macro), f, text, fix, args...)
    @test body(:(x ≡ missing)) ==
        tc(GlobalRef(Base, :≡), "x ≡ missing", "ismissing.(x)", :x, :missing)
    @test body(:(nothing ≡ x)) ==
        tc(GlobalRef(Base, :≡), "nothing ≡ x", "isnothing.(x)", :nothing, :x)
    @test body(:(x ≢ missing)) ==
        tc(GlobalRef(Base, :≢), "x ≢ missing", ".!ismissing.(x)", :x, :missing)
    @test body(:(x ≢ nothing)) ==
        tc(GlobalRef(Base, :≢), "x ≢ nothing", ".!isnothing.(x)", :x, :nothing)
    @test body(:(a ≡ b)) == :(a ≡ b)
    tcall = TableOps._trapcall
    @test tcall(:where, ≡, "t", "f", 1, missing) === false
    @test msg(() -> tcall(:where, ≢, "x ≢ missing", ".!ismissing.(x)", [1], missing)) ==
        "where: a test on a whole column gives one value, not one per row. " *
        "Got x ≢ missing. Write .!ismissing.(x) to test each value."
end

@testset "rewriter: ! of a function" begin
    @test TableOps._not(ismissing) isa Function
    @test !ismissing(1) == TableOps._not(ismissing)(1)
    @test count(TableOps._not(ismissing), [1, missing, 2]) == 2
    @test TableOps._not.(ismissing) isa Function
    @test body(:(count(!ismissing, x))) == Expr(:call, :count, bc(:_not, :ismissing), :x)
    @test rwval("count(!ismissing, x)"; x = [1, missing, 2], ismissing = ismissing) == 2
    @test rwval("filter(!isnan, x)"; x = [1.0, NaN, 2.0], isnan = isnan) == [1.0, 2.0]
    @test msg(() -> TableOps._not(1)) ==
        "!: a condition must be Bool or missing. Got 1 of type Int64. " *
        "Use a Bool condition such as x .> 0."
end

@testset "rewriter: get with a function and do blocks" begin
    d = Dict(1 => 10)
    tc = TableOps._trapcall
    wc(got, fix) = "mutate: a test on a whole column gives one value, " *
        "not one per row. Got $got. Write $fix to test each value."
    @test msg(() -> tc(:mutate, get, "get(f, d, x)", "get.(f, Ref(d), x)", () -> 0, d,
                       [1, 3])) == wc("get(f, d, x)", "get.(f, Ref(d), x)")
    @test tc(:mutate, get, "t", "f", () -> 0, d, 1) == 10
    @test tc(:mutate, get, "t", "f", () -> 0, d, 5) == 0
    @test tc(:mutate, get, "t", "f", () -> 0, [5, 6], 2) == 6
    @test tc(:mutate, get, "t", "f", d, 1, 0) == 10
    @test msg(() -> tc(:mutate, get, "get(d, x, 0)", "f", d, [1], 0)) ==
        wc("get(d, x, 0)", "f")
    # the fix wraps the dictionary, not the function
    t = body(:(get(() -> 0, d, x)))
    @test t.args[1] == GlobalRef(TableOps, :_trapcall)
    @test occursin("Ref(d)", t.args[5]) && !occursin("Ref(()", t.args[5])
    # a call that heads a do block is not checked
    b = body(:(get(d, x) do; 0; end))
    @test b.head === :do && b.args[1] == :(get(d, x))
    @test Base.remove_linenums!(b.args[2]) == Base.remove_linenums!(:(() -> 0))
    b = body(:(get(d, ismissing(x)) do; 0; end))
    @test b.head === :do && b.args[1].args[1] == :get
    @test b.args[1].args[3].args[1] == GlobalRef(TableOps, :_trapcall)
    @test rw(:(get(d, x) do; 0; end))[2].calls == [:get]
    @test rwval("get(d, x) do; 0; end"; d = d, x = 1) == 10
    @test rwval("get(d, x) do; 0; end"; d = d, x = 7) == 0
end

@testset "rewriter: compound assignment" begin
    b, c = rw(:(x += 1))
    @test b == :(x = x .+ 1) && c.names == [:x]
    for (op, dop) in ((:+, :.+), (:-, :.-), (:*, :.*), (:/, :./), (:^, :.^), (:%, :.%),
                      (:÷, :.÷), (:&, :.&), (:|, :.|), (:⊻, :.⊻))
        e = Expr(Symbol(op, "="), :x, :y)
        @test body(e) == Expr(:(=), :x, Expr(:call, dop, :x, :y))
    end
    # the input column is not changed
    x0 = [1, 2, 3]
    x = copy(x0)
    f = Core.eval(@__MODULE__, Expr(:->, :x, Expr(:block, body(:(x += 1)), :x)))
    @test Base.invokelatest(f, x) == [2, 3, 4] && x == x0
    f = Core.eval(@__MODULE__, Expr(:->, Expr(:tuple, :x, :y),
        Expr(:block, body(:(begin t = x; t *= y; t + 1 end)))))
    @test Base.invokelatest(f, x, [2, 2, 2]) == [3, 5, 7] && x == x0
    @test rw(:(begin t = x; t *= y; t + 1 end))[2].names == [:x, :y]
    # not listed, and inside a lambda: as written
    @test body(:(x //= 2)) == :(x //= 2)
    @test body(:(x <<= 2)) == :(x <<= 2)
    @test Base.remove_linenums!(body(:(map(v -> (v += 1; v), x)))) ==
        Base.remove_linenums!(:(map(v -> (v += 1; v), x)))
end

@testset "rewriter: anonymous function, local, Base.:op" begin
    b, c = rw(:(map(function (v) v + y end, x)))
    @test c.names == [:y, :x]
    @test Base.remove_linenums!(b) ==
        Base.remove_linenums!(:(map(function (v) v + y end, x)))
    @test rw(:(map(function (v::Int, w; k = 1) v + w + k end, x)))[2].names == [:x]
    @test rw(:(function (v) v + 1 end))[2].names == Symbol[]
    @test_throws ArgumentError rw(:(function f(v) v end))
    @test_throws ArgumentError rw(:(function (x::Int)(y) y end))
    @test rw(:(begin local t = x; t + y end))[2].names == [:x, :y]
    @test rw(:(begin local t; t + y end))[2].names == [:y]
    @test rw(:(begin local a, b = 1, 2; a + b + y end))[2].names == [:y]
    @test rw(:(begin local t = t + 1; t end))[2].names == [:t]
    @test rw(:(begin q = t + 1; t end))[2].names == [:t]
    @test body(:(Base.:(==)(x, y))) == :(x .== y)
    @test body(:(Base.:+(a, b, c))) == Expr(:call, :.+, :a, :b, :c)
    @test body(:(Base.:-(a))) == :(.-a)
    @test body(:(Base.:!(x))) == bc(:_not, :x)
    @test body(:(Base.:<(a, 1))) == :(a .< 1)
    @test rw(:(Base.:+(a, b)))[2].calls == Any[]
    @test rw(:(Base.:(==)(a, b)))[2].calls == Any[]
    @test body(:(Base.:in(x, s))) == body(:(x in s))
    @test body(:(Base.:(==)(x, y)); bound = [:Base]) == :(Base.:(==)(x, y))
    @test body(:(Base.:⊆(x, y))) == :(Base.:⊆(x, y))
    @test body(:(x |> sum)) == :(x |> sum)
    @test rwval("Base.:+(a, b)"; a = [1, 2], b = [10, 20]) == [11, 22]
end

@testset "rewriter: no change in place (X9)" begin
    x9(got, fix) = "macro: an expression must not change a name in place. Got $got. $fix"
    sfx(x) = " If $x is a variable you mean to change, write \$$x."
    cp(x) = "Copy first: write t = copy($x), then change t."
    bind(t, rhs) = "Bind $t to a copy where it is set: $t = copy($rhs)."
    bang(base, name, x, call = name) = "Use the form without ! ($base for $name), " *
        "or copy first: t = copy($x), then $call(t)."
    bangl(base, name, t, rhs) = "Use the form without ! ($base for $name), " *
        "or bind $t to a copy where it is set: $t = copy($rhs)."
    lhs(t) = "The target may share memory with an input column. " *
             "Copy first: write t = copy($t), then change t."
    atdot(r) = "Inside @. an assignment is .=, which changes $r in place. " *
        "Write the value without an assignment."
    ps(src) = Meta.parse(src)
    chk(src, fix; got = string(ps(src))) = msg(() -> rw(ps(src))) == x9(got, fix)
    # a free name, at depth 0
    @test msg(() -> rw(:(x .+= 1))) == x9("x .+= 1", "Write x = x .+ 1." * sfx("x"))
    @test msg(() -> rw(:(x .-= y * 2))) ==
        x9("x .-= y * 2", "Write x = x .- y * 2." * sfx("x"))
    @test msg(() -> rw(:(x .= 0))) ==
        x9("x .= 0", "Write x = 0 to bind a new value." * sfx("x"))
    @test msg(() -> rw(:(x .÷= 2))) == x9("x .÷= 2", "Write x = x .÷ 2." * sfx("x"))
    @test msg(() -> rw(:(x .⊻= y))) == x9("x .⊻= y", "Write x = x .⊻ y." * sfx("x"))
    @test msg(() -> rw(:(x .⊻= y .+ 1))) ==
        x9("x .⊻= y .+ 1", "Write x = x .⊻ (y .+ 1)." * sfx("x"))
    @test chk("x .%= 2", "Write x = x .% 2." * sfx("x"))
    @test msg(() -> rw(:(x[1] = 0))) == x9("x[1] = 0", cp("x") * sfx("x"))
    @test msg(() -> rw(:(x[i, j] = 0))) == x9("x[i, j] = 0", cp("x") * sfx("x"))
    @test msg(() -> rw(:(x[i] += 1))) == x9("x[i] += 1", cp("x") * sfx("x"))
    @test msg(() -> rw(:(x[i] .= 0))) == x9("x[i] .= 0", cp("x") * sfx("x"))
    @test msg(() -> rw(:(x[i] .+= 1))) == x9("x[i] .+= 1", cp("x") * sfx("x"))
    @test msg(() -> rw(:(x.f = 1))) == x9("x.f = 1", cp("x") * sfx("x"))
    @test msg(() -> rw(:(x.f .= 1))) == x9("x.f .= 1", cp("x") * sfx("x"))
    @test msg(() -> rw(:(sort!(x)))) ==
        x9("sort!(x)", bang("sort", "sort!", "x") * sfx("x"))
    @test msg(() -> rw(:(push!(x, 1)))) ==
        x9("push!(x, 1)", bang("push", "push!", "x") * sfx("x"))
    @test msg(() -> rw(:(fill!(x[1:2], 0)))) ==
        x9("fill!(x[1:2], 0)", bang("fill", "fill!", "x") * sfx("x"))
    @test msg(() -> rw(:(Base.sort!(x; rev = true)))) ==
        x9("Base.sort!(x; rev = true)",
           bang("sort", "sort!", "x", "Base.sort!") * sfx("x"))
    @test msg(() -> rw(:(x |> sort!))) ==
        x9("x |> sort!", bang("sort", "sort!", "x") * sfx("x"))
    @test msg(() -> rw(:(get!(d, k) do; 0; end))) ==
        x9("get!(d, k)", bang("get", "get!", "d") * sfx("d"))
    # inside a lambda, a comprehension or a generator too
    @test msg(() -> rw(:(x == y ? sort!(x) : y))) ==
        x9("sort!(x)", bang("sort", "sort!", "x") * sfx("x"))
    @test msg(() -> rw(:(map(v -> (x[1] = 0; v), y)))) ==
        x9("x[1] = 0", cp("x") * sfx("x"))
    @test msg(() -> rw(:(map(v -> push!(x, v), y)))) ==
        x9("push!(x, v)", bang("push", "push!", "x") * sfx("x"))
    @test msg(() -> rw(:([push!(x, v) for v in y]))) ==
        x9("push!(x, v)", bang("push", "push!", "x") * sfx("x"))
    @test msg(() -> rw(:(sum(sort!(x) for v in y)))) ==
        x9("sort!(x)", bang("sort", "sort!", "x") * sfx("x"))
    # a forced column :x is always a column
    @test chk("sort!(:x)", bang("sort", "sort!", ":x"))
    @test chk(":x .= 0", cp(":x"))
    @test chk("(:x)[1] = 0", cp(":x"))
    @test chk(":x .+= 1", cp(":x"))
    @test chk("push!(:x, 1)", bang("push", "push!", ":x"))
    @test chk(":x |> sort!", bang("sort", "sort!", ":x"))
    @test msg(() -> rw(:(map(x -> sort!(:x), y)))) ==
        x9("sort!(:x)", bang("sort", "sort!", ":x"))
    @test msg(() -> rw(:(begin x = copy(y); sort!(:x) end))) ==
        x9("sort!(:x)", bang("sort", "sort!", ":x"))
    # in @. an = is .=
    @test chk("@. x = x + 1", atdot("x") * sfx("x"); got = "x = x + 1")
    @test chk("@. x += 1", atdot("x") * sfx("x"); got = "x += 1")
    @test chk("@__dot__ x = 0", atdot("x") * sfx("x"); got = "x = 0")
    @test chk("@. x[1] = 0", cp("x") * sfx("x"); got = "x[1] = 0")
    @test msg(() -> rw(:(begin t = x; @. t += 1 end))) == x9("t += 1", atdot("t"))
    @test rw(ps("@. x + 1")) isa Tuple
    @test rw(ps("@. map(v -> v + 1, x)")) isa Tuple
    @test rw(ps("(@. x + 1) + (y += 1)"))[1].args[3] == :(y = y .+ 1)
    # a function first: the second argument is changed
    for (src, base, name, root) in (
            ("filter!(v -> v > 0, x)", "filter", "filter!", "x"),
            ("filter!(isodd, x)", "filter", "filter!", "x"),
            ("map!(v -> v + 1, x, x)", "map", "map!", "x"),
            ("map!(abs, y, x)", "map", "map!", "y"),
            ("replace!(v -> v + 1, x)", "replace", "replace!", "x"),
            ("replace!(abs, x)", "replace", "replace!", "x"),
            ("replace!(x, 1 => 2)", "replace", "replace!", "x"),
            ("replace!(x, 1 => 2, 3 => 4; count = 1)", "replace", "replace!", "x"),
            ("broadcast!(+, x, x, 1)", "broadcast", "broadcast!", "x"),
            ("accumulate!(+, x, y)", "accumulate", "accumulate!", "x"),
            ("mergewith!(+, d, e)", "mergewith", "mergewith!", "d"),
            ("get!(() -> 0, d, k)", "get", "get!", "d"),
            ("get!(function (v) 0 end, d, k)", "get", "get!", "d"),
            ("get!(d, k, 0)", "get", "get!", "d"),
            ("foo!(v -> v, x)", "foo", "foo!", "x"),
            ("unique!(abs, x)", "unique", "unique!", "x"),
            ("unique!(v -> v, x)", "unique", "unique!", "x"),
            ("sum!(abs, r, x)", "sum", "sum!", "r"),
            ("sum!(r, x)", "sum", "sum!", "r"))
        m = msg(() -> rw(ps(src)))
        @test startswith(m, "macro: an expression must not change a name in place. Got ")
        @test endswith(m, ". " * bang(base, name, root) * sfx(root))
        @test !occursin("copy(isodd)", m) && !occursin("copy(abs)", m)
    end
    @test msg(() -> rw(:(filter!(x) do v; v > 0; end))) ==
        x9("filter!(x)", bang("filter", "filter!", "x") * sfx("x"))
    @test msg(() -> rw(:(replace!(x) do v; v + 1; end))) ==
        x9("replace!(x)", bang("replace", "replace!", "x") * sfx("x"))
    # .! is an operator, not a !-function
    @test body(:(.!flag)) == :(.!flag)
    @test body(:(.!x .& y)) == :((.!x) .& y)
    @test body(:(x .& .!y)) == :(x .& (.!y))
    @test rw(:(.!flag))[2].calls == Any[]
    @test rwval(".!x .& y"; x = [true, false], y = [true, true]) == [false, true]
    @test rwval("x .& .!y"; x = [true, false], y = [false, true]) == [true, false]
    @test rwval("map(v -> .!v, x)"; x = [true, false]) == [false, true]
    # dotted !-calls
    @test chk("push!.(x, 1)", bang("push", "push!", "x", "push!.") * sfx("x"))
    @test chk("sort!.(x)", bang("sort", "sort!", "x", "sort!.") * sfx("x"))
    @test chk("x .|> sort!", bang("sort", "sort!", "x", "sort!.") * sfx("x"))
    @test rw(ps("sort!.(\$x)")) isa Tuple
    # a call, adjoint or macro as target: X9 unless new
    for (src, l) in (("view(x, 1:2) .= 0", "view(x, 1:2)"), ("vec(x) .= 0", "vec(x)"),
                     ("x' .= 0", "x'"), ("reshape(x, 2, 2) .= 0", "reshape(x, 2, 2)"),
                     ("view(x, 1:2) .+= 1", "view(x, 1:2)"),
                     ("reinterpret(UInt8, x) .= 0", "reinterpret(UInt8, x)"),
                     ("selectdim(x, 1, 2) .= 0", "selectdim(x, 1, 2)"),
                     ("convert(Vector{Int}, x) .= 0", "convert(Vector{Int}, x)"),
                     ("oftype(x, x) .= 0", "oftype(x, x)"),
                     ("ifelse(true, x, y) .= 0", "ifelse(true, x, y)"),
                     ("values(x) .= 0", "values(x)"),
                     ("permutedims(x) .= 0", "permutedims(x)"),
                     ("view(\$x, 1:2) .= 0", "view(\$x, 1:2)"),
                     ("view(t, 1:2)[1] = 0", "view(t, 1:2)"))
        @test chk(src, lhs(l))
    end
    @test chk("(@view x[1:2]) .= 0", lhs("@view x[1:2]"); got = "(@view x[1:2]) .= 0")
    @test chk("(@views x[1:2]) .= 0", lhs("@views x[1:2]"); got = "(@views x[1:2]) .= 0")
    @test chk("@. view(x, 1:2) .= 0", lhs("view(x, 1:2)"); got = "view(x, 1:2) .= 0")
    @test chk("sort!(view(x, 1:2))", lhs("view(x, 1:2)"))
    @test chk("fill!(x', 0)", lhs("x'"))
    @test chk("sort!(ifelse(true, x, y))", lhs("ifelse(true, x, y)"))
    @test msg(() -> rw(:(begin t = x; view(t, 1:2) .= 0 end))) ==
        x9("view(t, 1:2) .= 0", lhs("view(t, 1:2)"))
    # a local that may share memory with a column
    @test msg(() -> rw(:(begin t = x; t .+= 1 end))) == x9("t .+= 1", "Write t = t .+ 1.")
    @test msg(() -> rw(:(begin t = x; t .÷= 2 end))) ==
        x9("t .÷= 2", "Write t = t .÷ 2.")
    @test msg(() -> rw(:(begin t = x; t[1] = 0 end))) == x9("t[1] = 0", bind("t", "x"))
    @test msg(() -> rw(:(begin t = x; sort!(t) end))) ==
        x9("sort!(t)", bangl("sort", "sort!", "t", "x"))
    @test msg(() -> rw(:(let t = x; t[1] = 0; t end))) == x9("t[1] = 0", bind("t", "x"))
    @test msg(() -> rw(:(begin local t = x; t .= 0 end))) ==
        x9("t .= 0", "Write t = 0 to bind a new value.")
    @test msg(() -> rw(:(map(v -> (t = ifelse(true, x, y); t[1] = 0; v), y)))) ==
        x9("t[1] = 0", bind("t", "ifelse(true, x, y)"))
    @test msg(() -> rw(:(begin t = x; t = y; t[1] = 0 end))) ==
        x9("t[1] = 0", bind("t", "y"))
    @test msg(() -> rw(:(begin (a, b) = (x, y); a[1] = 0 end))) ==
        x9("a[1] = 0", "Bind a to a copy where it is set.")
    for rhs in ("view(x, 1:2)", "vec(x)", "reshape(x, 2, 2)", "x'", "(@view x[1:2])",
                "x.f", "x[1:2]", "identity(x)", "reinterpret(UInt8, x)", "transpose(x)",
                "parent(x)", "convert(Vector{Int}, x)", "float(x)", "x", "Int[1, 2]",
                "adjoint(x)", "selectdim(x, 1, 2)", "PermutedDimsArray(x, (2, 1))",
                "ifelse(true, x, y)", "oftype(x, x)", "values(x)", "permutedims(x)",
                "x |> identity", "Base.inferencebarrier(x)", "AbstractVector{Int}(x)",
                "dropdims(reshape(x, 2, 1); dims = 2)", "getproperty(y, :a)",
                "something(x)", "coalesce(x, 1)", "foo(x)", "x |> foo", "x |> (v -> v)")
        e = ps("begin t = $rhs; t[1] = 0 end")
        @test msg(() -> rw(e)) == x9("t[1] = 0", bind("t", string(ps(rhs))))
    end
    # allowed: fresh locals, parameters, $x, rebinding
    for src in ("begin t = copy(x); t .+= 1; t end", "begin t = x .+ 1; t[1] = 0; t end",
                "begin t = x + 1; t[1] = 0; t end", "begin t = [1, 2]; push!(t, 3); t end",
                "let t = zeros(3); t .= 1; t end",
                "begin t = x; t = t .+ 1; t[1] = 0; t end",
                "begin t = [v for v in x]; t[1] = 0; t end",
                "begin t = similar(x); t .= 0 end", "begin x = x .+ 1; x .+= 1; x end",
                "begin local t; t = copy(x); t[1] = 0 end",
                "begin t = sort(x); t[1] = 0; t end",
                "begin t = map(v -> v + 1, x); push!(t, 0); t end",
                "begin t = unique(x); t[1] = 0 end", "begin t = x |> sort; t[1] = 0 end",
                "begin t = reverse(x); t[1] = 0 end",
                "begin t = filter(isodd, x); t[1] = 0 end",
                "begin t = Set(x); push!(t, 1) end",
                "begin t = Dict(1 => 2); t[2] = 3 end",
                "begin t = Array{Int}(undef, 2); t[1] = 0 end",
                "begin t = cat(x, y); t[1] = 0 end",
                "begin t = x |> sort |> collect; t[1] = 0 end",
                "begin t = Base.sort(x); t[1] = 0 end",
                "begin t = deepcopy(x); t[1] = 0 end", "begin t = fill(0, 3); t .= 1 end",
                "begin t = x .|> abs; t[1] = 0 end", "begin t = abs.(x); t[1] = 0 end",
                "begin t = Vector{Int}(); push!(t, 1); t end",
                "begin d = Dict(); d[1] = 2; d end",
                "begin s = Set{Int}(); push!(s, 1) end",
                "begin t = Int[]; push!(t, 1); t end",
                "begin t = Dict{Int,Int}(); t[1] = 2; t end",
                "begin t = vcat(x, y); t[1] = 0; t end",
                "begin t = hcat(x, y); t[1] = 0 end",
                "begin t = [1 2; 3 4]; t[1] = 0; t end",
                "begin t = Float64[v for v in x]; t[1] = 0; t end",
                "begin t = [v for v in x]; filter!(isodd, t) end",
                "begin t = similar(x); map!(abs, t, x); t end",
                "begin t = copy(x); replace!(t, 1 => 2); t end",
                "begin t = copy(x); replace!(abs, t) end",
                "begin t = copy(x); get!(() -> 0, t, 1) end",
                "begin t = copy(x); filter!(t) do v; v > 0; end end",
                "filter!(v -> v > 0, \$x)", "get!(\$d, k, 0)",
                "copy(x) .= 0", "zeros(3) .= 1", "similar(x) .= 0", "@. x + 1",
                "map(v -> (v[1] = 0; v), x)", "map(v -> push!(v, 1), x)",
                "x = 5", "x += 1", "sort(x)", "x |> sort", "!x", "x != y", "isempty(x)",
                "sort!(\$x)", "push!(\$x, 1)", "\$x[1] = 0", "\$x .+= 1", "(\$x)[1] .= 0",
                "x |> \$f", "foo!(1, x)", "[sort!(v) for v in x]", "push!(1, x)")
        @test rw(ps(src)) isa Tuple
    end
    # the column is not changed by what is allowed
    function unchanged(src, x, want)
        x0 = copy(x)
        f = Core.eval(@__MODULE__, Expr(:->, :x, Expr(:block, body(ps(src)))))
        Base.invokelatest(f, x) == want && x == x0
    end
    @test unchanged("begin t = copy(x); t .+= 1; t[1] = 0; t end", [1, 2, 3], [0, 3, 4])
    @test unchanged("begin t = x .+ 1; sort!(t, rev = true); t end", [1, 2, 3], [4, 3, 2])
    @test unchanged("begin t = [v for v in x]; filter!(isodd, t) end", [1, 2, 3], [1, 3])
    @test unchanged("begin t = similar(x); map!(abs, t, x); t end", [-1, 2], [1, 2])
    @test unchanged("begin t = copy(x); replace!(t, 1 => 9); t end", [1, 2, 1], [9, 2, 9])
    @test unchanged("begin t = copy(x); replace!(abs, t); t end", [-1, 2], [1, 2])
    @test unchanged("begin t = Vector{Int}(); push!(t, 1); t end", [1, 2], [1])
    @test unchanged("begin t = copy(x); filter!(t) do v; v > 1; end; t end", [1, 2, 3],
                    [2, 3])
    @test unchanged("begin t = Dict(); t[1] = 2; length(t) end", [1], 1)
    @test unchanged("begin t = x |> sort; t[1] = 0; t end", [3, 1, 2], [0, 2, 3])
    @test unchanged("begin t = reverse(x); t[1] = 0; t end", [3, 1, 2], [0, 1, 3])
    @test unchanged("begin t = Vector(x); t[1] = 0; t end", [3, 1, 2], [0, 1, 2])
    @test unchanged("begin t = Array(x); t[1] = 0; t end", [3, 1, 2], [0, 1, 2])
    @test unchanged("begin t = vcat(x); t[1] = 0; t end", [3, 1, 2], [0, 1, 2])
    @test unchanged("begin t = collect(x); t[1] = 0; t end", [3, 1, 2], [0, 1, 2])
    @test unchanged("begin copy(x) .= 0; 1 end", [3, 1, 2], 1)
end

@testset "rewriter: isa in a chain" begin
    tc(f, text, fix, args...) = Expr(:call, GlobalRef(TableOps, :_trapcall),
        QuoteNode(:macro), f, text, fix, args...)
    b, c = rw(:(0 < x isa Real))
    @test b == Expr(:call, :.&, :(0 .< x),
        tc(:isa, "x isa Real", "isa.(x, Real)", :x, :Real))
    @test c.names == [:x, :Real] && c.calls == [:isa]
    @test msg(() -> rwval("0 < x isa Real"; x = [1, 2], Real = Real)) ==
        "macro: a test on a whole column gives one value, not one per row. " *
        "Got x isa Real. Write isa.(x, Real) to test each value."
    @test rwval("0 < x isa Real"; x = 5, Real = Real) === true
    @test body(:(@. 0 < x isa Real)).args[3] ==
        Expr(:call, :.&, :(0 .< x), :(isa(x, Real)))
    @test Base.remove_linenums!(body(:(map(v -> 0 < v isa Real, x)))) ==
        Base.remove_linenums!(:(map(v -> 0 < v isa Real, x)))
end

@testset "rewriter: any other target is refused" begin
    x9(got, fix) = "macro: an expression must not change a name in place. Got $got. $fix"
    lhs(t) = "The target may share memory with an input column. " *
             "Copy first: write t = copy($t), then change t."
    ps(src) = Meta.parse(src)
    for (src, got, t) in (
            ("(x::Vector{Int}) .= 0", "(x::Vector{Int}) .= 0", "x::Vector{Int}"),
            ("sort!(x::Vector{Int})", "sort!(x::Vector{Int})", "x::Vector{Int}"),
            ("fill!(x::Vector{Int}, 0)", "fill!(x::Vector{Int}, 0)", "x::Vector{Int}"),
            ("(x::Vector{Int})[1] = 0", "(x::Vector{Int})[1] = 0", "x::Vector{Int}"),
            ("(begin x end) .= 0", "(begin x end) .= 0", "begin x end"),
            ("(let; x end) .= 0", "(let x end) .= 0", "let x end"),
            ("map(v -> ((true ? x : y) .= 0; v), y)", "(if true x else y end) .= 0",
             "if true x else y end"),
            ("map(v -> (sort!(true ? x : y); v), y)", "sort!(if true x else y end)",
             "if true x else y end"),
            ("(x,)[1] .= 0", "((x,))[1] .= 0", "(x,)"),
            ("(a = x,).a .= 0", "((a = x,)).a .= 0", "(a = x,)"))
        @test msg(() -> rw(ps(src))) == x9(got, lhs(t))
    end
    # a new array, or a variable the user forces
    for src in ("push!(Int[], 1)", "push!([], 1)", "fill!(similar(x), 0)",
                "foo!(1, x)", "sort!(\$x)", "\$x[1] = 0",
                "(\$x)[1] .= 0", "sort!(copy(x))", "push!(Vector{Int}(), 1)",
                "map(v -> (v::Int)[1], x)", "sort!(1)", "sort!(\"a\")", "(t = [x]; 1)")
        @test rw(ps(src)) isa Tuple
    end
    # a name that holds a container with x in it is not followed
    @test rw(ps("begin t = [x]; t[1] .= 0 end")) isa Tuple
end

using Test, TableOps
isdefined(@__MODULE__, :same_table) || include("checks.jl")

rw(e; bound = Symbol[]) = (c = TableOps._Ctx(); (TableOps._rw(e, Set{Symbol}(bound), c), c))
body(e; kw...) = first(rw(e; kw...))
bc(f, args...) = Expr(:., GlobalRef(TableOps, f), Expr(:tuple, args...))
# The checked call of an identity test, as written.
idc(op, a, b, ta, tb, fix, ra = a, rb = b) = Expr(:call, GlobalRef(TableOps, :_trapcall),
    QuoteNode(:macro), GlobalRef(Base, op), "$ta $op $tb", fix, ra, rb)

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
    @test body(:(a === b)) == idc(:(===), :a, :b, "a", "b", "a .=== b")
    @test body(:(a !== b)) == idc(:(!==), :a, :b, "a", "b", "a .!== b")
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
    @test body(:(a === b === c)) == Expr(:call, :.&,
        idc(:(===), :a, :b, "a", "b", "a .=== b"),
        idc(:(===), :b, :c, "b", "c", "b .=== c"))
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
    @test body(:(x === y)) == tc(eq, "x === y", "x .=== y", :x, :y)
    @test body(:(x !== y + 1)) == tc(ne, "x !== y + 1", "x .!== y + 1", :x, :(y .+ 1))
    @test body(:((x == 1) === y)) == tc(eq, "(x == 1) === y", "(x == 1) .=== y",
        :(x .== 1), :y)
    @test body(:(missing === nothing)) ==
        tc(eq, "missing === nothing", "missing .=== nothing", :missing, :nothing)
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
           :ismutabletype, :isprimitivetype, :isstructtype, :issingletontype)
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
    @test body(:(0 < x === y)) == Expr(:call, :.&, :(0 .< x),
        idc(:(===), :x, :y, "x", "y", "x .=== y"))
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
    @test rwval("0 < x .=== y"; x = v, y = v) == [true, false, true]
    @test rwval("0 < x .=== y"; x = v, y = copy(v)) == [true, false, true]
    @test rwval("0 < x === y"; x = 1, y = 1) === true
    @test msg(() -> rwval("0 < x === y"; x = v, y = v)) ==
        "macro: a test on a whole column gives one value, not one per row. " *
        "Got x === y. Write x .=== y to test each value."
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
    @test body(:(a ≡ b)) == idc(:≡, :a, :b, "a", "b", "a .=== b")
    @test body(:(a ≢ b)) == idc(:≢, :a, :b, "a", "b", "a .!== b")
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

t = Table(; x = [1, 2, 3], y = [10.0, 20.0, 30.0], g = ["a", "b", "a"])

# The spec of an expression for t, built in this scope.
macro specof(t, verb, e)
    v = verb.value
    esc(:(TableOps._deref($(TableOps._specexpr(v, e)), $t, $verb, Symbol[])))
end

# The same, with the columns earlier specs made.
macro specnew(t, verb, new, e)
    v = verb.value
    esc(:(TableOps._deref($(TableOps._specexpr(v, e)), $t, $verb, $new)))
end

# The recipe alone, so one recipe can meet two tables.
macro recipe(verb, e)
    esc(TableOps._specexpr(verb.value, e))
end

# A pick recipe, run in this scope and decided for t.
macro pick(t, verb, e)
    esc(:(TableOps._deref($(TableOps._pickexpr(verb.value, e)), $t, $verb, Symbol[])))
end

@testset "spec: shapes" begin
    @test @specof(t, :summarize, sum(y)) == (:y => sum)
    @test @specof(t, :mutate, cumsum(x)) == (:x => cumsum)
    @test @specof(t, :mutate, Base.cumsum(x)) == (:x => Base.cumsum)
    @test @specof(t, :mutate, :x) === :x
    @test @specof(t, :mutate, x) === :x
    @test @specof(t, :where, x) === :x
    # a where condition on columns is marked, other verbs not
    G = TableOps._GroupCond
    @test @specof(t, :where, sum(y)) == (:y => G(sum))
    @test @specof(t, :mutate, sum(y)) == (:y => sum)
    s = @specof(t, :where, y > 1)
    @test s.first == [:y] && s.second isa G{<:TableOps._MacroFn}
    @test TableOps._calls(s.second) == TableOps._calls(s.second.f)
    # a head that is not a Function is a general expression (M5)
    five = 5
    s = @specof(t, :where, five(y))
    @test s.first == [:y] && s.second isa G{<:TableOps._MacroFn}
    @test_throws MethodError s.second([1, 2])
    @test @specof(t, :where, y => each(>(1))).second isa TableOps.Each
    s = @specof(t, :where, x < y)
    @test s.first == [:x, :y] && s.second isa G && s.second([1, 5], [3, 4]) == [true, false]
    @test @specof(t, :where, n() > 1) isa TableOps._RowsFn
    # a literal Bool is a condition without columns, as a variable is
    @test @specof(t, :where, true) isa Returns{Bool}
    @test @specof(t, :where, false)(1) === false
    @test @specof(t, :mutate, sum(:y)) == (:y => sum)
    @test @specof(t, :mutate, n()) isa TableOps._RowsFn{typeof(identity)}
    s = @specof(t, :mutate, x + 1)
    @test s.first == [:x] && s.second isa TableOps._MacroFn{false}
    @test s.second([1, 2]) == [2, 3]
    s = @specof(t, :mutate, x + y)
    @test s.first == [:x, :y] && s.second([1, 2], [10, 20]) == [11, 22]
    s = @specof(t, :mutate, sum(x) + sum(y))
    @test s.first == [:x, :y] && s.second([1, 2], [10, 20]) == 33
    # f(x, y) is not a bare function of one column
    s = @specof(t, :mutate, atan(x, y))
    @test s.first == [:x, :y] && s.second isa TableOps._MacroFn
    # each column once, in the order of first use
    s = @specof(t, :mutate, y + x + y)
    @test s.first == [:y, :x]
end

@testset "spec: variables" begin
    k = 5
    s = @specof(t, :mutate, x + k)
    @test s.first == [:x] && s.second([1, 2]) == [6, 7]
    s = @specof(t, :mutate, k + x * k)
    @test s.second([1, 2]) == [10, 15]
    @test @specof(t, :mutate, k * 2) === 10
    @test @specof(t, :mutate, k) === 5
    @test @specof(t, :mutate, sum(k)) === 5
    @test @specof(t, :mutate, [1, 2, 3]) == [1, 2, 3]
    @test @specof(t, :mutate, "EU") == "EU"
    r = @specof(t, :where, k > 3)
    @test r isa Returns && r(nothing) === true
    # a column wins over a variable of the same name
    x = 100
    @test @specof(t, :mutate, x) === :x
    @test @specof(t, :mutate, x + 1).second([1]) == [2]
    # $ forces the variable
    @test @specof(t, :mutate, $x) === 100
    s = @specof(t, :mutate, x + $x)
    @test s.second([1, 2]) == [101, 102]
    s = @specof(t, :mutate, :x + $x + x)
    @test s.first == [:x, :x] && s.second([1, 2], [1, 2]) == [102, 104]
    # a name that is neither
    @test msg(() -> @specof(t, :mutate, zz + 1)) ==
        "mutate: a name is neither a column nor a variable. Got :zz. " *
        "Available columns: :x, :y, :g. To use a variable, define it before this call."
    @test msg(() -> @specof(Table(; revenue = [1]), :mutate, revenu + 1)) ==
        "mutate: a name is neither a column nor a variable. Got :revenu. " *
        "Did you mean :revenue? To use a variable, define it before this call."
    @test msg(() -> @specof(t, :mutate, :zz + 1)) ==
        "mutate: column not found. Got :zz. Available columns: :x, :y, :g."
    @test msg(() -> @specof(t, :mutate, sum(:zz))) ==
        "mutate: column not found. Got :zz. Available columns: :x, :y, :g."
end

@testset "spec: n()" begin
    s = @specof(t, :mutate, n() * 2)
    @test s isa TableOps._RowsFn && s(3) == 6
    s = @specof(t, :mutate, sum(x) / n())
    @test s.first == [:x] && s.second isa TableOps._MacroFn{true}
    @test s.second([1, 2, 3]) == 2.0
    k = 4
    s = @specof(t, :mutate, k / n())
    @test s isa TableOps._RowsFn && s(2) == 2.0
end

@testset "spec: function form pieces" begin
    @test @specof(t, :mutate, x -> x) isa Function
    @test @specof(t, :mutate, tt -> nrow(tt)) isa Function
    @test @specof(t, :mutate, x => sum) == (:x => sum)
    @test @specof(t, :mutate, [x, y] => ((a, b) -> a .+ b)).first == [:x, :y]
    @test @specof(t, :mutate, :x => each(sqrt)).first == :x
    k = [:y]
    @test @specof(t, :mutate, k => sum) == ([:y] => sum)
    @test @specof(t, :mutate, [x, :y] => sum) == ([:x, :y] => sum)
end

@testset "spec: calls and _needed" begin
    mycount(v) = length(v)
    s = @specof(t, :mutate, mycount(x) + sum(y))
    @test s.second.calls == (mycount, sum)
    @test TableOps._calls(s.second) == (mycount, sum)
    @test TableOps._calls(sum) == ()
    # a repeat counts once; unknown or bound roots are dropped
    @test @specof(t, :mutate, sum(x) + sum(y)).second.calls == (sum,)
    @test @specof(t, :mutate, zz.fn(x) + sum(x)).second.calls == (sum,)
    @test @specof(t, :mutate, map(o -> o.fn(1), x)).second.calls == (map,)
    sp = TableOps._specs(:mutate, (), (; z = @specof(t, :mutate, x + y)))[1]
    @test sp.calls == () && TableOps._needed(sp, t) == [:x, :y]
    sp = TableOps._specs(:summarize, (), (; z = @specof(t, :summarize, sum(y))))[1]
    @test sp.f === sum && sp.inputs == [:y] && TableOps._needed(sp, t) == [:y]
    sp = TableOps._specs(:summarize, (), (; z = @specof(t, :summarize, n())))[1]
    @test TableOps._needed(sp, t) == Symbol[] && isempty(sp.inputs)
    sp = TableOps._specs(:summarize, (), (; z = @specof(t, :summarize, sum(y) / n())))[1]
    @test TableOps._needed(sp, t) == [:y]
end

@testset "spec: inferred" begin
    k = 2
    s = @specof(t, :mutate, x * k + y)
    @test @inferred(s.second([1, 2], [1.0, 2.0])) == [3.0, 6.0]
    s = @specof(t, :mutate, sum(x) / n())
    @test @inferred(s.second([1, 2, 3])) == 2.0
    @test @inferred(TableOps._fill((TableOps._Col(), 5, TableOps._Col()), (1, 2))) ==
        (1, 5, 2)
end

@testset "spec: grouped table and new columns" begin
    gt = group_by(t, :g)
    @test @specof(gt, :summarize, sum(y)) == (:y => sum)
    @test TableOps._deref(TableOps._NameRef(:a, 1), t, :mutate, [:a]) === :a
    @test TableOps._deref(TableOps._NameRef(:a, 1), t, :mutate, Symbol[]) === 1
    @test TableOps._deref(7, t, :mutate, Symbol[]) === 7
end

@testset "spec: a function in a pick position" begin
    nref(n, v) = TableOps._NameRef(n, v)
    deref(r, t = t) = TableOps._deref(r, t, :select, Symbol[])
    @test msg(() -> deref(nref(:count, count))) ==
        "select: a name is not a column. Got :count. Available columns: :x, :y, :g. " *
        "To use the function as a predicate, write \$count."
    @test msg(() -> deref(nref(:revenu, sum), Table(; revenue = [1]))) ==
        "select: a name is not a column. Got :revenu. Did you mean :revenue? " *
        "To use the function as a predicate, write \$revenu."
    # a column wins, and any other value is used as it is
    @test deref(nref(:x, sum)) === :x
    @test TableOps._deref(nref(:count, count), t, :select, [:count]) === :count
    @test deref(nref(:k, 5)) === 5
    @test deref(nref(:k, [:x, :y])) == [:x, :y]
    @test deref(nref(:k, :x)) === :x
    @test msg(() -> deref(nref(:zz, TableOps._UNDEF))) ==
        "select: a name is neither a column nor a variable. Got :zz. " *
        "Available columns: :x, :y, :g. To use a variable, define it before this call."
end

@testset "spec: whole-column predicates" begin
    wc(got, fix, verb = "mutate") = "$verb: a test on a whole column gives one value, " *
        "not one per row. Got $got. Write $fix to test each value."
    # The spec's function on the columns, as a verb runs it.
    function runspec(sp, t)
        cols = sp.first isa Symbol ? [sp.first] : sp.first
        sp.second(AbstractVector[TableOps._column(t, c, :mutate) for c in cols]...)
    end
    m = Table(; x = [1, missing, 3])
    @test msg(() -> runspec(@specof(m, :mutate, ismissing(x)), m)) ==
        wc("ismissing(x)", "ismissing.(x)")
    @test msg(() -> runspec(@specof(m, :mutate, isnothing(x)), m)) ==
        wc("isnothing(x)", "isnothing.(x)")
    @test msg(() -> runspec(@specof(m, :mutate, x === missing), m)) ==
        wc("x === missing", "ismissing.(x)")
    @test msg(() -> runspec(@specof(m, :mutate, missing === x), m)) ==
        wc("missing === x", "ismissing.(x)")
    @test msg(() -> runspec(@specof(m, :mutate, x === nothing), m)) ==
        wc("x === nothing", "isnothing.(x)")
    @test msg(() -> runspec(@specof(m, :mutate, x !== missing), m)) ==
        wc("x !== missing", ".!ismissing.(x)")
    @test msg(() -> runspec(@specof(m, :mutate, nothing !== x), m)) ==
        wc("nothing !== x", ".!isnothing.(x)")
    @test msg(() -> runspec(@specof(m, :where, x !== missing), m)) ==
        wc("x !== missing", ".!ismissing.(x)", "where")
    @test msg(() -> runspec(@specof(m, :where, isequal(x, 1)), m)) ==
        wc("isequal(x, 1)", "isequal.(x, 1)", "where")
    @test @specof(m, :where, isequal.(x, 1)).first == [:x]
    @test msg(() -> runspec(@specof(m, :mutate, ismissing(:x)), m)) ==
        wc("ismissing(:x)", "ismissing.(:x)")
    @test msg(() -> runspec(@specof(m, :mutate, ismissing(x) ? 0 : x), m)) ==
        wc("ismissing(x)", "ismissing.(x)")
    @test msg(() -> runspec(@specof(m, :summarize, sum(!ismissing(x))), m)) ==
        wc("ismissing(x)", "ismissing.(x)", "summarize")
    # not only a bare name: any argument that is a vector
    @test msg(() -> runspec(@specof(m, :mutate, ismissing(x + 1)), m)) ==
        wc("ismissing(x + 1)", "ismissing.(x + 1)")
    @test msg(() -> runspec(@specof(m, :mutate, x + 1 === missing), m)) ==
        wc("x + 1 === missing", "ismissing.(x + 1)")
    # a scalar is fine, whatever it is made from
    @test runspec(@specof(m, :mutate, ismissing(sum(x))), m) === true
    @test runspec(@specof(m, :mutate, sum(x) === missing), m) === true
    @test runspec(@specof(m, :mutate, ismissing(length(x))), m) === false
    k = missing
    @test @specof(m, :mutate, ismissing(k)) === true
    @test @specof(m, :mutate, isequal(k, 1)) === false
    @test @specof(m, :mutate, k === missing) === true
    @test @specof(m, :mutate, ismissing($k)) === true
    # a vector variable is the same trap
    vv = [1, 2]
    @test msg(() -> @specof(m, :mutate, ismissing($vv))) ==
        wc("ismissing(\$vv)", "ismissing.(\$vv)")
    @test msg(() -> @specof(m, :mutate, ismissing(vv))) ==
        wc("ismissing(vv)", "ismissing.(vv)")
    # not columns: a bound name, a dotted call
    @test @specof(m, :mutate, map(w -> ismissing(w), x)).first == [:x]
    @test @specof(m, :mutate, ismissing.(x)).first == [:x]
    @test @specof(m, :mutate, .!ismissing.(x)).first == [:x]
    @test @specof(m, :mutate, x == missing).first == [:x]
    # the call of the function is not a bare spec of one column
    s = @specof(m, :mutate, ismissing(x))
    @test s.first == [:x] && s.second isa TableOps._MacroFn
    @test TableOps._calls(s.second) == (ismissing,)
    s = @specof(m, :where, ismissing(x))
    @test s.first == [:x] && s.second isa TableOps._GroupCond{<:TableOps._MacroFn}
    @test TableOps._calls(@specof(m, :mutate, Base.isapprox(x, 1) + 1).second) ==
        (Base.isapprox,)
    # an unknown name is reported first
    @test msg(() -> @specof(m, :mutate, ismissing(zz))) ==
        "mutate: a name is neither a column nor a variable. Got :zz. " *
        "Available columns: :x. To use a variable, define it before this call."
    # the other Base functions that test one value (D20)
    mm = Table(; x = [1.0, missing, 3.0], y = [1.0, 2.5, 3.0])
    @test msg(() -> runspec(@specof(mm, :mutate, isapprox(x, y)), mm)) ==
        wc("isapprox(x, y)", "isapprox.(x, y)")
    @test msg(() -> runspec(@specof(mm, :mutate, Base.isapprox(x, y)), mm)) ==
        wc("Base.isapprox(x, y)", "Base.isapprox.(x, y)")
    @test msg(() -> runspec(@specof(mm, :mutate, isapprox(x - y, 0; atol = 1)), mm)) ==
        wc("isapprox(x - y, 0; atol = 1)", "isapprox.(x - y, 0; atol = 1)")
    @test msg(() -> runspec(@specof(mm, :where, isless(x, 2)), mm)) ==
        wc("isless(x, 2)", "isless.(x, 2)", "where")
    @test msg(() -> runspec(@specof(mm, :summarize, sum(iszero(y))), mm)) ==
        wc("iszero(y)", "iszero.(y)", "summarize")
    @test msg(() -> runspec(@specof(mm, :mutate, x isa Real), mm)) ==
        wc("x isa Real", "isa.(x, Real)")
    @test msg(() -> runspec(@specof(mm, :mutate, isfile(:x)), mm)) ==
        wc("isfile(:x)", "isfile.(:x)")
    kk = 2.0
    @test @specof(mm, :mutate, isapprox(kk, 1.0)) === false
    @test @specof(mm, :mutate, kk isa Real) === true
    @test @specof(mm, :mutate, isapprox(kk, 2.0; atol = 0.1)) === true
    @test runspec(@specof(mm, :mutate, isapprox(sum(y), 6.5)), mm) === true
    @test @specof(mm, :mutate, x ≈ 1.0).first == [:x]
    @test @specof(mm, :mutate, isapprox.(x, 1.0)).first == [:x]
    # a question about the whole column is a spec of that column
    @test @specof(mm, :mutate, isempty(x)) == (:x => isempty)
    @test @specof(mm, :mutate, issorted(y)) == (:y => issorted)
    # a call is checked once, and is type-stable for scalars
    @test @inferred(TableOps._trapcall(:mutate, ismissing, "t", "f", 1)) === false
    @test @inferred(TableOps._trapcall(:mutate, isapprox, "t", "f", 1.0, 1.1;
                                       atol = 0.2)) === true
    @test msg(() -> TableOps._trapcall(:where, ismissing, "ismissing(x)",
        "ismissing.(x)", [1])) == wc("ismissing(x)", "ismissing.(x)", "where")
end

@testset "spec: n() only, calls and zero groups" begin
    mycount(n) = n + 1
    s = @specof(t, :mutate, mycount(n()) * 2)
    @test s isa TableOps._RowsFn && s(2) == 6
    @test TableOps._calls(s) == (mycount,)
    sp = TableOps._specs(:mutate, (), (; z = s))[1]
    @test sp.calls == (mycount,) && isempty(sp.inputs)
    @test TableOps._calls(@specof(t, :mutate, n() * 2)) == ()
    @test TableOps._calls(@specof(t, :mutate, n())) == ()
    w = @specof(t, :where, mycount(n()) > 2)
    @test TableOps._calls(w) == (mycount,)
    # a grouped table with no rows has no groups
    e = group_by(Table(; x = Int[], g = String[]), :g)
    k1 = @specof(e, :summarize, n())
    k2 = @specof(e, :summarize, n() * 10)
    # zero groups: n() is Int[], a function of n() Missing[]
    @test summarize(e; k = k1).k == Int[]
    @test summarize(e; k = k2).k isa Vector{Missing} && isempty(summarize(e; k = k2).k)
end

@testset "spec: new columns of earlier mutate specs" begin
    mk(sp) = TableOps._specs(:mutate, (), (; z = sp))[1]
    w = 100
    s = @specnew(t, :mutate, [:w], w + x)
    @test s.first == [:w, :x] && s.second([1, 2], [3, 4]) == [4, 6]
    @test mk(s).inputs == [:w, :x]
    # without it the variable is used
    s = @specnew(t, :mutate, Symbol[], w + x)
    @test s.first == [:x] && s.second([1, 2]) == [101, 102]
    s = @specnew(t, :mutate, [:w2], w2 + x)
    @test s.first == [:w2, :x] && mk(s).inputs == [:w2, :x]
    @test msg(() -> @specnew(t, :mutate, Symbol[], w2 + x)) ==
        "mutate: a name is neither a column nor a variable. Got :w2. " *
        "Available columns: :x, :y, :g. To use a variable, define it before this call."
    @test @specnew(t, :mutate, [:w2], w2) === :w2
end

@testset "spec: a head that is not a function, and heads that are not call1" begin
    # Vector(x) is a copy, as in Julia (M5)
    s = @specof(t, :mutate, Vector(x))
    @test s.first == [:x] && s.second isa TableOps._MacroFn
    r = s.second([1, 2])
    @test r == [1, 2] && r isa Vector{Int}
    s = @specof(t, :mutate, Float64(x))
    @test s.second isa TableOps._MacroFn
    @test_throws MethodError s.second([1, 2])
    # a Function head keeps the bare-function spec
    @test @specof(t, :mutate, Base.sum(x)) == (:x => Base.sum)
    # these are general: a call of one column, but not f => x
    f = sum
    for k in (@specof(t, :mutate, -x), @specof(t, :mutate, !x), @specof(t, :mutate, +x),
              @specof(t, :mutate, in(x)), @specof(t, :mutate, $f(x)),
              @specof(t, :mutate, Base.:+(x)))
        @test k.first == [:x] && k.second isa TableOps._MacroFn
    end
    for e in (:(-x), :(!x), :(+x), :(in(x)), :($f(x)), :(Base.:+(x)))
        @test TableOps._kind(e) === :general
    end
    @test @specof(t, :mutate, -x).second([1, -2]) == [-1, 2]
    @test @specof(t, :mutate, +x).second([1, -2]) == [1, -2]
    @test @specof(t, :mutate, $f(x)).second([1, 2]) == 3
    @test @specof(t, :mutate, Base.:+(x)).second([1, 2]) == [1, 2]
end

@testset "spec: !flag in where stays a per-row condition" begin
    tf = Table(; flag = [true, false, true], v = [1, 2, 3])
    s = @specof(tf, :where, !flag)
    G = TableOps._GroupCond
    @test s.first == [:flag] && s.second isa G{<:TableOps._MacroFn}
    @test where(tf, s).v == [2]
    gtf = group_by(Table(; flag = [true, false, true], v = [1, 2, 3], g = [1, 1, 2]), :g)
    @test where(gtf, @specof(gtf, :where, !flag)).v == [2]
    @test where(tf, @specof(tf, :where, !flag && v > 1)).v == [2]
end

@testset "spec: no columns, odd names, grouped, two tables" begin
    @test msg(() -> @specof(Table(), :mutate, q + 1)) ==
        "mutate: a name is neither a column nor a variable. Got :q. " *
        "The table has no columns. To use a variable, define it before this call."
    tn = Table(; var"my col" = [1, 2], ü = [3, 4])
    s = @specof(tn, :mutate, var"my col" + ü)
    @test s.first == [Symbol("my col"), :ü] && s.second([1, 2], [3, 4]) == [4, 6]
    @test @specof(tn, :mutate, var"my col") === Symbol("my col")
    @test @specof(tn, :mutate, :ü) === :ü
    gt = group_by(t, :g)
    @test @specof(gt, :mutate, g) === :g
    s = @specof(gt, :summarize, g == "a")
    @test s.first == [:g] && s.second(["a", "b"]) == [true, false]
    @test @specof(gt, :mutate, x + 1).first == [:x]
    # one recipe, decided afresh for each table
    k2 = 50
    rec = @recipe(:mutate, k2 + y)
    s = TableOps._deref(rec, Table(; y = [1]), :mutate, Symbol[])
    @test s.first == [:y] && s.second([1]) == [51]
    s = TableOps._deref(rec, Table(; y = [1], k2 = [2]), :mutate, Symbol[])
    @test s.first == [:k2, :y] && s.second([2], [1]) == [3]
end

@testset "pick recipes" begin
    @test @pick(t, :select, -x) == except(:x)
    @test @pick(t, :select, except(x, y)) == except(:x, :y)
    @test repr(@pick(t, :select, -[x, y])) == repr(except([:x, :y]))
    @test @pick(t, :arrange, desc(x)) == desc(:x)
    @test @pick(t, :arrange, desc(:x)) == desc(:x)
    @test @pick(t, :arrange, desc("x")) == desc("x")
    @test @pick(t, :select, x) === :x
    @test @pick(t, :select, [x, :y, "g"]) == [:x, :y, "g"]
    v = [:x, :y]
    @test @pick(t, :select, $v) === v
    @test @pick(t, :select, $(:y)) === :y
    p = @pick(t, :select, startswith("a"))
    @test p isa Function && p("abc") && !p("xbc")
    p = @pick(t, :select, of_type(Real))
    @test p == of_type(Real)
    @test @pick(t, :select, everything()) == everything()
    @test msg(() -> TableOps._pickexpr(:select, :(x:y))) ==
        "@select: a range of columns is not supported. Got x:y. " *
        "Name the columns, or use a picker such as startswith(\"a\") or of_type(Int)."
    @test msg(() -> TableOps._pickexpr(:arrange, :(desc(x + 1)))) ==
        "@arrange: desc takes a column name. Got desc(x + 1). " *
        "Compute the key with mutate first, then sort by its name."
    # a function in a pick position is a missing column
    count = sum
    @test msg(() -> @pick(t, :select, count)) ==
        "select: a name is not a column. Got :count. Available columns: :x, :y, :g. " *
        "To use the function as a predicate, write \$count."
end

@testset "spec: an assignment stays inside the expression" begin
    xs = [1.0, 3.0]
    function blk()
        s = 0
        sp = @specof(t, :mutate, begin s = sum(x); x ./ s end)
        r = @inferred(sp.second(xs))
        (s, r)
    end
    @test blk() == (0, [0.25, 0.75])
    function top()
        s = 0
        sp = @specof(t, :mutate, (s = sum(x)) + 1)
        r = @inferred(sp.second(xs))
        (s, r)
    end
    @test top() == (0, 5.0)
    function lt()
        s = 0
        sp = @specof(t, :mutate, let; s = sum(x); s end)
        r = @inferred(sp.second(xs))
        (s, r)
    end
    @test lt() == (0, 4.0)
    function tup()
        a, b = 0, 0
        sp = @specof(t, :mutate, begin (a, b) = (sum(x), 2); a + b end)
        r = @inferred(sp.second(xs))
        (a, b, r)
    end
    @test tup() == (0, 0, 6.0)
    function grp()
        gt = group_by(Table(; x = [1.0, 2.0, 3.0, 4.0], g = [1, 1, 2, 2]), :g)
        s = 0
        sp = @specof(gt, :mutate, begin s = sum(x); x ./ s end)
        r = mutate(gt; z = sp).z
        (s, r)
    end
    @test grp() == (0, [1 / 3, 2 / 3, 3 / 7, 4 / 7])
    # a nested scope is its own; an outer local is shared
    function nested()
        s = 0
        sp = @specof(t, :mutate, map(v -> (s = v; s + 1), x))
        r = sp.second(xs)
        (s, r)
    end
    @test nested() == (0, [2.0, 4.0])
    function shared()
        s = 0
        sp = @specof(t, :mutate, begin s = 0.0; map(v -> (s += v; s), x) end)
        r = sp.second(xs)
        (s, r)
    end
    @test shared() == (0, [1.0, 4.0])
    function gen()
        s = 0
        sp = @specof(t, :mutate, [(s = v; s + 1) for v in x])
        r = sp.second(xs)
        (s, r)
    end
    @test gen() == (0, [2.0, 4.0])
    function dob()
        s = 0
        sp = @specof(t, :mutate, map(x) do v; s = v; s + 1 end)
        r = sp.second(xs)
        (s, r)
    end
    @test dob() == (0, [2.0, 4.0])
    # an iterator or filter is in the enclosing scope
    function gen_iter()
        s = 0
        sp = @specof(t, :mutate, [v + 1 for v in (s = x; s)])
        r = @inferred(sp.second(xs))
        (s, r)
    end
    @test gen_iter() == (0, [2.0, 4.0])
    function gen_filter()
        s = 0
        sp = @specof(t, :mutate, [v > 2 for v in x if (s = v) > 0])
        r = @inferred(sp.second(xs))
        (s, r)
    end
    @test gen_filter() == (0, [false, true])
    function gen_second()
        s = 0
        sp = @specof(t, :mutate, [u for v in x for u in (s = v; (s,))])
        r = @inferred(sp.second(xs))
        (s, r)
    end
    @test gen_second() == (0, [1.0, 3.0])
    # a nested lambda that reads and writes a free name
    function readwrite()
        s = 10.0
        sp = @specof(t, :mutate, map(v -> (s = s + v), x))
        r = sp.second(xs)
        (s, r)
    end
    @test readwrite() == (10.0, [11.0, 14.0])
    # a name read anywhere is shared, in any order
    function order_late()
        s = 10.0
        sp = @specof(t, :mutate, begin f = v -> (s = v); f(1.0); x .+ s end)
        r = sp.second(xs)
        (s, r)
    end
    @test order_late() == (10.0, [2.0, 4.0])
    function order_early()
        s = 10.0
        sp = @specof(t, :mutate, begin g = w -> s; f = v -> (s = v); f(1.0); x .+ g(0) end)
        r = sp.second(xs)
        (s, r)
    end
    @test order_early() == (10.0, [2.0, 4.0])
    function order_gen()
        s = 10.0
        sp = @specof(t, :mutate, begin [(s = v) for v in x]; x .+ s end)
        r = sp.second(xs)
        (s, r)
    end
    @test order_gen() == (10.0, [4.0, 6.0])
    # a name read before it is assigned is a parameter
    @test @specof(t, :mutate, (x = x .+ 1; x)).second([1, 2]) == [2, 3]
    c = rw(:(begin s = sum(x); x ./ s end))[2]
    @test c.assigned == [:s] && c.names == [:x]
    @test rw(:(map(v -> (s = v; s), x)))[2].assigned == Symbol[]
    @test rw(:(let a = x; a + 1 end))[2].assigned == Symbol[]
end

@testset "spec: identity comparisons of columns are refused" begin
    tf = Table(; flag = Union{Missing,Bool}[true, false, missing, true, true],
               v = [1, 2, 3, 4, 5], w = [1, 0, 3, 0, 5], g = [1, 1, 1, 2, 2])
    gf = group_by(tf, :g)
    wc(verb, got, fix) = "$verb: a test on a whole column gives one value, " *
        "not one per row. Got $got. Write $fix to test each value."
    @test msg(() -> where(gf, @specof(gf, :where, flag === true))) ==
        wc("where", "flag === true", "flag .=== true")
    @test msg(() -> where(tf, @specof(tf, :where, flag === true))) ==
        wc("where", "flag === true", "flag .=== true")
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, flag === true))) ==
        wc("mutate", "flag === true", "flag .=== true")
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, v !== w))) ==
        wc("mutate", "v !== w", "v .!== w")
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, v ≡ w))) ==
        wc("mutate", "v ≡ w", "v .=== w")
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, v ≢ w))) ==
        wc("mutate", "v ≢ w", "v .!== w")
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, v + 1 === w))) ==
        wc("mutate", "v + 1 === w", "v + 1 .=== w")
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, 0 < v === w))) ==
        wc("mutate", "v === w", "v .=== w")
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, v !== missing))) ==
        wc("mutate", "v !== missing", ".!ismissing.(v)")
    # the dotted forms are the answer
    @test where(gf, @specof(gf, :where, flag .=== true)).v == [1, 4, 5]
    @test mutate(tf; z = @specof(tf, :mutate, flag .=== true)).z ==
        [true, false, false, true, true]
    @test mutate(tf; z = @specof(tf, :mutate, flag .!== true)).z ==
        [false, true, true, false, false]
    @test mutate(tf; z = @specof(tf, :mutate, 0 < v .=== w)).z ==
        [true, false, true, false, true]
    # a qualified head is the same test
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, Base.:(===)(v, w)))) ==
        wc("mutate", "v === w", "v .=== w")
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, Core.:(===)(v, w)))) ==
        wc("mutate", "v === w", "v .=== w")
    @test msg(() -> where(gf, @specof(gf, :where, Base.:(===)(v, w)))) ==
        wc("where", "v === w", "v .=== w")
    @test msg(() -> where(gf, @specof(gf, :where, Core.:(===)(v, w)))) ==
        wc("where", "v === w", "v .=== w")
    @test msg(() -> where(gf, @specof(gf, :where, (===)(v, w)))) ==
        wc("where", "v === w", "v .=== w")
    @test @specof(tf, :mutate, Base.:(===)(1, 1)) === true
    @test @specof(tf, :mutate, Core.:(===)(1, 2)) === false
    # any module path, and the operators of every spelling
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, Main.:(===)(v, w)))) ==
        wc("mutate", "v === w", "v .=== w")
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, Main.TableOps.:(!==)(v, w)))) ==
        wc("mutate", "v !== w", "v .!== w")
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, Base.:≡(v, w)))) ==
        wc("mutate", "v ≡ w", "v .=== w")
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, Core.:≢(v, w)))) ==
        wc("mutate", "v ≢ w", "v .!== w")
    @test @specof(tf, :mutate, Main.:(===)(1, 1)) === true
    @test @specof(tf, :mutate, map(u -> Main.:(===)(u, 1), v)).second([1, 2]) ==
        [true, false]
    # a string literal keeps its quotes in the fix
    @test msg(() -> where(gf, @specof(gf, :where, Core.:(===)(g, "a")))) ==
        wc("where", "g === \"a\"", "g .=== \"a\"")
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, "a" !== v))) ==
        wc("mutate", "\"a\" !== v", "\"a\" .!== v")
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, v === 'c'))) ==
        wc("mutate", "v === 'c'", "v .=== 'c'")
    @test rw(:(v === "a"))[1].args[5] == "v .=== \"a\""
    @test rw(:("a" === missing))[1].args[5] == "ismissing.(\"a\")"
    # an array or a skipmissing wrapper is a whole column too
    @test msg(() -> mutate(tf; z = @specof(tf, :mutate, skipmissing(flag) === 1))) ==
        wc("mutate", "skipmissing(flag) === 1", "skipmissing(flag) .=== 1")
    M = [1 2; 3 4]
    @test msg(() -> @specof(tf, :mutate, M === 1)) == wc("mutate", "M === 1", "M .=== 1")
    @test msg(() -> TableOps._trapcall(:mutate, ismissing, "t", "f", skipmissing([1]))) ==
        wc("mutate", "t", "f")
    # a scalar on both sides is an ordinary identity test
    k = 1
    vv = [1, 2]
    @test @specof(tf, :mutate, k === 1) === true
    @test @specof(tf, :mutate, $k !== 1) === false
    @test @specof(tf, :mutate, k ≡ 1) === true
    @test @specof(tf, :mutate, 0 < k === 1) === true
    s = @specof(tf, :mutate, sum(v) === 15)
    @test s.first == [:v] && s.second([1, 2, 12]) === true
    @test msg(() -> @specof(tf, :mutate, vv === vv)) ==
        wc("mutate", "vv === vv", "vv .=== vv")
    @test @specof(tf, :mutate, map(u -> u === 1, v)).second([1, 2]) == [true, false]
end

@testset "spec: a function held by a name is not a constant" begin
    pred = tt -> tt.v .> 2
    @test @specof(t, :where, pred) === pred
    tv = Table(; v = [1, 2, 3, 4])
    @test where(tv, @specof(tv, :where, pred)).v == [3, 4]
    k = 3
    @test @specof(tv, :where, k > 2) isa Returns
end

@testset "spec: an assignment in a condition or a branch is refused" begin
    x9(got) = "@mutate: an assignment or a ! call inside a condition or branch is not " *
        "supported in an expression. Got $got. Both branches run for every row. " *
        "Compute the values before, for example a = …; b = …; c ? a : b."
    ex(e) = msg(() -> TableOps._specexpr(:mutate, e))
    @test ex(:(begin s = 0; true ? (s = 1) : (s = 2); x .+ s end)) == x9("s = 1")
    @test ex(:(c ? x : (s = 2))) == x9("s = 2")
    @test ex(:(c ? x : (s += 2))) == x9("s += 2")
    @test ex(:(if (s = 1) > 0; x else y end)) == x9("s = 1")
    @test ex(:(if c; x elseif (s = 2) > 0; y else x end)) == x9("s = 2")
    @test ex(:(false && (s = 5))) == x9("s = 5")
    @test ex(:(c || (s = 5))) == x9("s = 5")
    @test ex(:(c ? (a, b) = (1, 2) : x)) == x9("(a, b) = (1, 2)")
    @test ex(:(c ? (s = 1; s) : x)) == x9("s = 1")
    @test ex(:(c ? let; s = 1; s end : x)) == x9("s = 1")
    # both branches run, so a nested scope is refused too
    # an iterator binds, it does not assign
    @test ex(:(c ? [v + 1 for v in x if v > 0] : x)) === nothing
    @test ex(:(c ? [u for v in x for u in (v,)] : x)) === nothing
    @test ex(:(c ? map(v -> v + 1, x) : x)) === nothing
    @test ex(:(c ? map(v -> (s = v; s), x) : x)) == x9("s = v")
    @test ex(:(c ? [(s = v) for v in x] : x)) == x9("s = v")
    @test ex(:(c ? map(x) do v; s = v; s end : x)) == x9("s = v")
    @test ex(:(begin s = 0.0; false ? map(v -> (s = v), x) : x; x .+ s end)) == x9("s = v")
    @test ex(:(begin s = 0.0; true ? x : map(v -> (s = v), x); x .+ s end)) == x9("s = v")
    @test ex(:(begin y = s; false ? map(v -> (s = v), x) : x; x .+ s end)) == x9("s = v")
    @test ex(:(begin s = 0.0; false ? [v for v in x if (s = v) > 0] : x end)) ==
        x9("s = v")
    @test ex(:(begin s = 0.0; false ? [v for v in (s = 5.0; x)] : x end)) == x9("s = 5.0")
    @test ex(:(begin s = 0.0; false && any(v -> (s = v; true), x) end)) == x9("s = v")
    @test ex(:(begin s = 0.0; false ? map(x) do v; s = v end : x end)) == x9("s = v")
    @test ex(:(begin a = [0.0]; false ? push!(a, 1.0) : a; x .+ length(a) end)) ==
        x9("push!(a, 1.0)")
    @test ex(:(c ? sort!.([x]) : x)) == x9("sort!.([x])")
    @test ex(:(begin a = [0.0]; c ? Base.push!(a, 1) : x end)) == x9("Base.push!(a, 1)")
    @test ex(:(begin a = [0.0]; c ? x : (a .= 9.0) end)) == x9("a .= 9.0")
    @test ex(:(begin a = [0.0]; false ? (a |> empty!) : a; x .+ length(a) end)) ==
        x9("a |> empty!")
    @test ex(:(begin a = [0.0]; false ? (a .|> empty!) : a; x end)) == x9("a .|> empty!")
    @test ex(:(begin a = [0.0]; c ? (a |> Base.empty!) : a; x end)) ==
        x9("a |> Base.empty!")
    @test ex(:(begin a = [0.0]; c ? (a |> length) : x end)) === nothing
    # a free name changed in place is still X9
    @test occursin("must not change a name in place", ex(:(c ? sort!(x) : x)))
    # inside a lambda Julia's own ?: runs; a $ hole is an escape
    @test ex(:(map(v -> v > 1 ? (s = v) : 0, x))) === nothing
    @test ex(:(map(v -> v > 1 && (s = v), x))) === nothing
    @test ex(Expr(:if, :c, Expr(:$, :(s = 5)), :x)) === nothing
    @test ex(:(begin a = [0.0]; c ? x : sum!(a, x) end)) == x9("sum!(a, x)")
    # a let binding and an assignment outside a branch are fine
    @test ex(:(c ? (let a = 1; a end) : x)) === nothing
    @test ex(:(begin s = 1; c ? s : x end)) === nothing
    @test @specof(t, :mutate, begin a = 1; b = 2; true ? a : b end) == 1
end

@testset "@check_macro" begin
    dt = Table(; a = [1, 2])
    y = @check_macro(select(dt, :a), @select(dt, a))
    @test y isa Table
    y = @check_macro(select(dt, :a; b = :a), @select(dt, a; b = a))
    @test names(y) == [:a, :b]
    y = @check_macro(select(dt, :a; b = :a), @select(dt, a, b = a))
    @test names(y) == [:a, :b]
end

dt = Table(; store = ["A", "A", "B"], date = [1, 2, 1], revenue = [10.0, 20.0, 5.0])

@testset "@select, @rename, @relocate, @pull" begin
    y = @check_macro(select(dt, :store, :revenue), @select(dt, store, revenue))
    @test names(y) == [:store, :revenue]
    @check_macro(select(dt, :date, :store), @select(dt, date, store))
    @check_macro(select(dt, except(:date)), @select(dt, -date))
    @check_macro(select(dt, :store, except(:date, :store)),
                 @select(dt, store, -[date, store]))
    @check_macro(select(dt, except(:date, :store)), @select(dt, except(date, store)))
    @check_macro(select(dt, startswith("re")), @select(dt, startswith("re")))
    @check_macro(select(dt, of_type(Real)), @select(dt, of_type(Real)))
    @check_macro(select(dt, everything()), @select(dt, everything()))
    @check_macro(select(dt, [:store, :date]), @select(dt, [store, date]))
    @check_macro(select(dt, :store; total = :revenue), @select(dt, store; total = revenue))
    @check_macro(select(dt, :store; total = :revenue), @select(dt, store, total = revenue))
    @check_macro(select(dt, :revenue), @select(dt, :revenue))
    @check_macro(select(dt, "revenue"), @select(dt, "revenue"))
    @check_macro(select(dt, n -> n == "date"), @select(dt, n -> n == "date"))
    @check_macro(rename(dt; rev = :revenue), @rename(dt, rev = revenue))
    @check_macro(rename(dt; var"unit price" = :revenue),
                 @rename(dt, var"unit price" = revenue))
    @check_macro(relocate(dt, :revenue), @relocate(dt, revenue))
    @check_macro(relocate(dt, :revenue; before = :store),
                 @relocate(dt, revenue; before = store))
    @check_macro(relocate(dt, :store; after = :date), @relocate(dt, store, after = date))
    @check_macro(relocate(dt, :store; after = nothing),
                 @relocate(dt, store, after = nothing))
    @test @pull(dt, revenue) == [10.0, 20.0, 5.0]
    @test dt |> @pull(date) == [1, 2, 1]
    # a variable holds the picks when it is not a column
    cols = [:store, :date]
    @check_macro(select(dt, :store, :date), @select(dt, cols))
    one = :date
    @check_macro(select(dt, :date), @select(dt, one))
    @check_macro(select(dt, :date, :store), @select(dt, $[:date, :store]))
    # a column wins over a variable of the same name
    store = :revenue
    @check_macro(select(dt, :store), @select(dt, store))
    @check_macro(select(dt, :revenue), @select(dt, $store))
    # a function is not a column: $name uses it as a predicate
    pred = startswith("re")
    fnmsg(name, hint) = "select: a name is not a column. Got :$name. $hint " *
        "To use the function as a predicate, write \$$name."
    @test msg(() -> @select(dt, pred)) ==
        fnmsg("pred", "Available columns: :store, :date, :revenue.")
    @test msg(() -> @select(dt, count)) ==
        fnmsg("count", "Available columns: :store, :date, :revenue.")
    @test msg(() -> @select(dt, -pred)) == msg(() -> @select(dt, pred))
    @test msg(() -> @relocate(dt, store; after = pred)) ==
        replace(msg(() -> @select(dt, pred)), "select:" => "relocate:")
    revenu = startswith("x")
    @test msg(() -> @select(dt, revenu)) == fnmsg("revenu", "Did you mean :revenue?")
    @check_macro(select(dt, startswith("re")), @select(dt, $pred))
    @check_macro(select(dt, except(startswith("re"))), @select(dt, -$pred))
end

@testset "@where" begin
    @test @where(dt, revenue > 6) |> pull(:revenue) == [10.0, 20.0]
    @check_macro(where(dt, :revenue => each(>(6))), @where(dt, revenue > 6))
    @check_macro(where(dt, :store => each(==("A")), :revenue => each(<(15))),
                 @where(dt, store == "A", revenue < 15))
    @check_macro(where(dt, :store => each(==("A")), :revenue => each(<(15))),
                 @where(dt, store == "A" && revenue < 15))
    @check_macro(where(dt, :date => each(x -> 1 <= x < 2)), @where(dt, 1 <= date < 2))
    @check_macro(where(dt, :store => each(in(["B"]))), @where(dt, store in ["B"]))
    @check_macro(where(dt, :store => each(in(["B"]))), @where(dt, store ∈ ["B"]))
    @check_macro(where(dt, :revenue => each(!=(10.0))), @where(dt, revenue != 10.0))
    @check_macro(where(dt, :revenue => each(x -> x ≠ 10.0)), @where(dt, revenue ≠ 10.0))
    @check_macro(where(dt, :date => each(x -> x ≤ 1)), @where(dt, date ≤ 1))
    @check_macro(where(dt, :date => each(x -> x ≥ 2)), @where(dt, date ≥ 2))
    @check_macro(where(dt, :date => each(x -> !(x == 1))), @where(dt, !(date == 1)))
    @check_macro(where(dt, :revenue => (r -> r .> sum(r) / 3)),
                 @where(dt, revenue > sum(revenue) / 3))
    flags = Table(; f = [true, false, missing], v = [1, 2, 3])
    @test @where(flags, f).v == [1]
    @test (flags |> @where(f)).v == [1]
    @test @where(flags, !f).v == [2]
    @test @where(flags, f || v == 2).v == [1, 2]
    @test @where(dt, store == "A", revenue > 100).revenue == Float64[]
    @check_macro(where(dt, :revenue => each(>(1))), @where(dt, :revenue > 1))
    # a function of the table, written out
    @check_macro(where(dt, t -> t.revenue .> 6), @where(dt, t -> t.revenue .> 6))
    @check_macro(where(dt, :revenue => each(>(6))), @where(dt, :revenue => each(>(6))))
    @check_macro(where(dt, :revenue => each(>(6))), @where(dt, revenue => each(>(6))))
    # variables only: one value for the whole table
    on = true
    @check_macro(where(dt, t -> true), @where(dt, on))
    off = false
    @test nrow(@where(dt, off)) == 0
    @test nrow(@where(dt, on && off)) == 0
    # & | ⊻, ∉ and ≈ are elementwise too
    @test @where(flags, f | (v > 2)).v == [1, 3]
    @test @where(flags, f ⊻ (v > 1)).v == [1, 2]
    @test @where(flags, (v > 1) & f).v == Int[]
    @test @where(dt, store ∉ ["B"]).revenue == [10.0, 20.0]
    @test @where(dt, revenue ≈ 10.0).date == [1]
    @test @where(dt, revenue ≉ 10.0).date == [2, 1]
    @check_macro(where(dt, :revenue => each(x -> x ≈ 10.0)), @where(dt, revenue ≈ 10.0))
    @check_macro(where(dt, :store => each(s -> s ∉ ["B"])), @where(dt, store ∉ ["B"]))
end

gt = group_by(dt, :store)               # A holds 10.0 and 20.0, B holds 5.0

@testset "@where: one value per group" begin
    y = @check_macro(where(gt, t -> sum(t.revenue) > 10),
                     @where(gt, sum(revenue) > 10))
    @test y isa GroupedTable && y.revenue == [10.0, 20.0]
    @test same_table(y, where(gt, t -> sum(t.revenue) > 10))
    # the function form takes one value per row (D21)
    @test msg(() -> where(gt, :revenue => (r -> sum(r) > 10))) ==
        "where: a condition on columns must give one value per row. Got condition 1 " *
        "gave true for 2 rows in group store = \"A\". Write :x => each(f) to test each " *
        "value, or a function of the table such as t -> … for one value for the whole " *
        "group."
    # a whole-vector predicate is stopped by R4
    @test msg(() -> @where(gt, isequal(revenue, 10.0))) ==
        "where: a test on a whole column gives one value, not one per row. Got " *
        "isequal(revenue, 10.0). Write isequal.(revenue, 10.0) to test each value."
    @test msg(() -> @where(gt, isless(revenue, date))) ==
        "where: a test on a whole column gives one value, not one per row. Got " *
        "isless(revenue, date). Write isless.(revenue, date) to test each value."
    @test msg(() -> @where(gt, isapprox(revenue, 10.0))) ==
        "where: a test on a whole column gives one value, not one per row. Got " *
        "isapprox(revenue, 10.0). Write isapprox.(revenue, 10.0) to test each value."
    @test msg(() -> @where(gt, ismissing(revenue + 1))) ==
        "where: a test on a whole column gives one value, not one per row. Got " *
        "ismissing(revenue + 1). Write ismissing.(revenue + 1) to test each value."
    # dotted, they are one value per row
    @test @where(gt, revenue ≈ 10 * date).date == [1, 2]
    @test @where(gt, revenue ≈ 10.0).date == [1]
    @test @where(gt, isless.(revenue, 15.0)).date == [1, 1]
    # a scalar made from the column is fine: one value per group
    @test @where(gt, !ismissing(sum(revenue))).date == [1, 2, 1]
    @test @where(gt, isapprox(sum(revenue), 30.0)).date == [1, 2]
    # a question about the whole column is one value per group
    @test @where(gt, issorted(revenue; rev = true)).date == [1]
    @test @where(gt, issorted(revenue)).date == [1, 2, 1]
    # a head that is not a function fails as Julia does (M5)
    five = 5
    @test_throws MethodError @where(gt, five(revenue))
    # a whole condition that is a lambda passes through
    @check_macro(where(gt, t -> sum(t.revenue) > 10), @where(gt, t -> sum(t.revenue) > 10))
    @check_macro(where(gt, t -> sum(t.revenue) > 10, :revenue => each(<(15))),
                 @where(gt, sum(revenue) > 10, revenue < 15))
    @test @where(gt, maximum(revenue) > 8, n() > 1).date == [1, 2]
    @test @where(gt, sum(revenue) > 100) isa GroupedTable
    @test nrow(@where(gt, sum(revenue) > 100)) == 0
    @test @where(gt, sum(revenue) > 1).date == [1, 2, 1]
    @test @where(gt, revenue == maximum(revenue)).date == [2, 1]
    @test @where(gt, n() > 1).date == [1, 2]
    @test @where(gt, ismissing.(revenue) || sum(revenue) > 10).date == [1, 2]
    # a table has no groups: still an error
    @test msg(() -> @where(dt, sum(revenue) > 10)) ==
        "where: a condition on columns must give one value per row. Got condition 1 " *
        "gave true for 3 rows. Write :x => each(f) to test each value, or a function " *
        "of the table such as t -> … for one value for the whole table."
    @test msg(() -> @where(dt, sum(revenue) > 10)) ==
        msg(() -> where(dt, :revenue => (r -> sum(r) > 10)))
    @test msg(() -> dt |> @where(sum(revenue) > 10)) ==
        msg(() -> @where(dt, sum(revenue) > 10))
    # a grouped table with no rows has no groups, so no rows, as in SQL
    ge = group_by(Table(; store = String[], revenue = Float64[]), :store)
    y = @where(ge, sum(revenue) > 10)
    @test y isa GroupedTable && nrow(y) == 0 && names(y) == [:store, :revenue]
    @test same_table(y, ge)
end

@testset "@mutate" begin
    y = @check_macro(mutate(dt; r2 = :revenue => (r -> r .* 2)),
                     @mutate(dt, r2 = revenue * 2))
    @test y.r2 == [20.0, 40.0, 10.0]
    @check_macro(mutate(dt; r = :revenue), @mutate(dt, r = revenue))
    @check_macro(mutate(dt; r = :revenue), @mutate(dt, r = :revenue))
    @check_macro(mutate(dt; a = :revenue => sum), @mutate(dt, a = sum(revenue)))
    @check_macro(mutate(dt; a = :date => cumsum), @mutate(dt, a = cumsum(date)))
    @check_macro(mutate(dt; z = [:revenue, :date] => ((r, d) -> r .+ d)),
                 @mutate(dt, z = revenue + date))
    @check_macro(mutate(dt; c = "EU"), @mutate(dt, c = "EU"))
    @check_macro(mutate(dt; c = 1), @mutate(dt, c = 1))
    @check_macro(mutate(dt; c = [7, 8, 9]), @mutate(dt, c = [7, 8, 9]))
    @check_macro(mutate(dt; n = t -> nrow(t)), @mutate(dt, n = n()))
    @check_macro(mutate(dt; big = :revenue => (r -> ifelse.(r .> 6, "y", "n"))),
                 @mutate(dt, big = revenue > 6 ? "y" : "n"))
    @check_macro(mutate(dt; l = :revenue => (r -> log.(r))), @mutate(dt, l = log.(revenue)))
    @check_macro(mutate(dt; l = :revenue => (r -> round.(r ./ 3; digits = 1))),
                 @mutate(dt, l = round.(revenue / 3; digits = 1)))
    @check_macro(mutate(dt; s = :store => (s -> string.("id_", s))),
                 @mutate(dt, s = "id_$store"))
    @check_macro(mutate(dt; s = :store => (s -> s .== "A")), @mutate(dt, s = store == "A"))
    @check_macro(mutate(dt; p = :revenue => (r -> r .^ 2)), @mutate(dt, p = revenue^2))
    @check_macro(mutate(dt; p = :date => (d -> d .% 2 .== 0)),
                 @mutate(dt, p = date % 2 == 0))
    # later specifications see the columns made before them
    y = @mutate(dt, a = date + 1, b = a * 2)
    @test y.b == [4, 6, 4]
    # a name that is not yet a column is the variable
    a = 100
    y = @mutate(dt, b = a + date, a = date)
    @test y.b == [101, 102, 101] && y.a == [1, 2, 1]
    # missing values propagate
    m = Table(; x = [1, missing, 3])
    @test isequal(@mutate(m, y = x + 1).y, [2, missing, 4])
    @test isequal(@mutate(m, y = x > 1).y, [false, missing, true])
    @test isequal(@mutate(m, y = x > 1 || x < 0).y, [false, missing, true])
    # a lambda written inside
    @test @mutate(dt, w = map(v -> v * 2, date)).w == [2, 4, 2]
    @test @mutate(dt, w = [v * 2 for v in date]).w == [2, 4, 2]
    @test @mutate(dt, w = date .+ (let z = 5; z end)).w == [6, 7, 6]
    # inside a lambda the operators are Julia's own, per element
    lc = Table(; ls = [[1, 2], [3, 4]])
    @test @mutate(lc, w = map(v -> v == [1, 2], ls)).w == [true, false]
    @test @mutate(lc, w = [v == [3, 4] for v in ls]).w == [false, true]
    @test @mutate(lc, w = map(v -> v in [[1, 2]], ls)).w == [true, false]
    @test @mutate(lc, w = map(v -> !isempty(v) && sum(v) > 3, ls)).w == [false, true]
    @test @mutate(dt, w = map(v -> v == 1, date) | (revenue > 6)).w == [true, true, true]
    @test @mutate(dt, w = map(v -> v + date[1], date)).w == [2, 3, 2]
    @test @mutate(dt, w = map(2) do v; v * revenue end).w == [20.0, 40.0, 10.0]
end

@testset "whole-column predicates are errors" begin
    wc(verb, got, fix) = "$verb: a test on a whole column gives one value, not one per " *
        "row. Got $got. Write $fix to test each value."
    m = Table(; x = [1, missing, 3], y = [1, 2, 3])
    @test msg(() -> @mutate(m, j = ismissing(x) ? -1 : x)) ==
        wc("mutate", "ismissing(x)", "ismissing.(x)")
    @test msg(() -> m |> @mutate(j = ismissing(x) ? -1 : x)) ==
        wc("mutate", "ismissing(x)", "ismissing.(x)")
    @test msg(() -> @mutate(m, j = isnothing(x))) ==
        wc("mutate", "isnothing(x)", "isnothing.(x)")
    @test msg(() -> @mutate(m, j = x === missing)) ==
        wc("mutate", "x === missing", "ismissing.(x)")
    @test msg(() -> @mutate(m, j = nothing === x)) ==
        wc("mutate", "nothing === x", "isnothing.(x)")
    @test msg(() -> @mutate(m, j = ismissing(:x))) ==
        wc("mutate", "ismissing(:x)", "ismissing.(:x)")
    @test msg(() -> @where(m, x !== missing)) ==
        wc("where", "x !== missing", ".!ismissing.(x)")
    @test msg(() -> @where(m, x !== nothing)) ==
        wc("where", "x !== nothing", ".!isnothing.(x)")
    @test msg(() -> @where(m, ismissing(x))) == wc("where", "ismissing(x)", "ismissing.(x)")
    @test msg(() -> @where(m, !ismissing(x))) ==
        wc("where", "ismissing(x)", "ismissing.(x)")
    @test msg(() -> @summarize(m, c = sum(ismissing(x)))) ==
        wc("summarize", "ismissing(x)", "ismissing.(x)")
    @test msg(() -> @mutate(group_by(m, :y), j = ismissing(x))) ==
        wc("mutate", "ismissing(x)", "ismissing.(x)")
    # a column made by an earlier specification counts too
    @test msg(() -> @mutate(m, a = x + 1, b = ismissing(a))) ==
        wc("mutate", "ismissing(a)", "ismissing.(a)")
    # any argument that is a vector, not only a bare name (D20)
    mf = Table(; x = [1.0, 2.0], y = [1.0, 2.5])
    @test msg(() -> @mutate(mf, j = ismissing(x + 1))) ==
        wc("mutate", "ismissing(x + 1)", "ismissing.(x + 1)")
    @test msg(() -> @mutate(mf, j = isapprox(x - y, 0; atol = 1))) ==
        wc("mutate", "isapprox(x - y, 0; atol = 1)", "isapprox.(x - y, 0; atol = 1)")
    @test msg(() -> @mutate(mf, j = Base.isapprox(x, y))) ==
        wc("mutate", "Base.isapprox(x, y)", "Base.isapprox.(x, y)")
    @test msg(() -> @mutate(mf, j = isapprox(x, y))) ==
        wc("mutate", "isapprox(x, y)", "isapprox.(x, y)")
    @test msg(() -> @where(mf, isless(x, y))) ==
        wc("where", "isless(x, y)", "isless.(x, y)")
    @test msg(() -> @mutate(mf, j = x isa Real)) ==
        wc("mutate", "x isa Real", "isa.(x, Real)")
    @test msg(() -> mf |> @mutate(j = x + 1 === missing)) ==
        wc("mutate", "x + 1 === missing", "ismissing.(x + 1)")
    @test msg(() -> @mutate(group_by(mf, :y), j = isapprox(x, y))) ==
        wc("mutate", "isapprox(x, y)", "isapprox.(x, y)")
    # a vector variable is the same trap
    vv = [1.0, 2.0]
    @test msg(() -> @mutate(mf, j = isapprox($vv, x))) ==
        wc("mutate", "isapprox(\$vv, x)", "isapprox.(\$vv, x)")
    @test msg(() -> @mutate(mf, j = isapprox(vv, 1.0))) ==
        wc("mutate", "isapprox(vv, 1.0)", "isapprox.(vv, 1.0)")
    # a scalar is fine, whatever it is made from
    @test @mutate(mf, j = ismissing(sum(x))).j == [false, false]
    @test @mutate(mf, j = isapprox(sum(x), 3.0)).j == [true, true]
    sc = missing
    @test @mutate(mf, j = ismissing($sc)).j == [true, true]
    @test @mutate(mf, j = sum(x) === missing).j == [false, false]
    @test @mutate(mf, j = isapprox($(sum(vv)), 3.0)).j == [true, true]
    # the fixes the messages give
    @test @mutate(mf, j = x ≈ y).j == [true, false]
    @test @mutate(mf, j = x ≈ y && x > 1).j == [false, false]
    @test @mutate(mf, j = isapprox.(x, y)).j == [true, false]
    @test @mutate(mf, j = isa.(x, Real)).j == [true, true]
    @test @mutate(mf, j = ismissing.(x + 1)).j == [false, false]
    @test @where(mf, !isapprox.(x, y)).x == [2.0]
    # the other whole-column functions (fix round 1)
    mc = Table(; x = [1, missing, 3])
    @test msg(() -> @mutate(mc, j = coalesce(x, 0))) ==
        wc("mutate", "coalesce(x, 0)", "coalesce.(x, 0)")
    @test msg(() -> @mutate(mc, j = string(x))) == wc("mutate", "string(x)", "string.(x)")
    @test msg(() -> @mutate(mc, j = cmp(x, 2))) == wc("mutate", "cmp(x, 2)", "cmp.(x, 2)")
    dd = Dict(1 => 10, 3 => 30)
    @test msg(() -> @mutate(mc, j = get(dd, x, 0))) ==
        wc("mutate", "get(dd, x, 0)", "get.(Ref(dd), x, 0)")
    @test msg(() -> @where(mc, haskey(dd, x))) ==
        wc("where", "haskey(dd, x)", "haskey.(Ref(dd), x)")
    @test isequal(@mutate(mc, j = coalesce.(x, 0)).j, [1, 0, 3])
    @test @mutate(mc, j = get.(Ref(dd), x, 0)).j == [10, 0, 30]
    @test @mutate(mc, j = replace(x, missing => 0)).j == [1, 0, 3]
    @test isequal(@mutate(mc, j = (@. ismissing(x))).j, [false, true, false])
    # a scalar and the element lookup of a vector are fine
    @test @mutate(mc, j = string(1)).j == fill("1", 3)
    @test @mutate(mc, j = get(dd, 1, 0)).j == [10, 10, 10]
    # a question about the whole column gives one value
    @test @mutate(mf, j = isempty(x)).j == [false, false]
    # the fixes the message gives
    @test @mutate(m, j = ismissing.(x) ? -1 : x).j == [1, -1, 3]
    @test @where(m, .!ismissing.(x)).y == [1, 3]
    @test @where(m, !ismissing.(x)).y == [1, 3]
    @test @mutate(m, j = isnothing.(x)).j == [false, false, false]
    # a variable, a name bound inside the expression: no error
    v = missing
    @test @mutate(m, j = ismissing(v)).j == [true, true, true]
    @test @mutate(m, j = v === missing).j == [true, true, true]
    @test @mutate(m, j = map(w -> ismissing(w), x)).j == [false, true, false]
    @test @mutate(m, j = [w === missing for w in x]).j == [false, true, false]
    # a column holding only missing
    allmiss = Table(; x = [missing, missing])
    @test msg(() -> @mutate(allmiss, j = x === missing)) ==
        wc("mutate", "x === missing", "ismissing.(x)")
    # the pipe form is the same call
    @test msg(() -> @mutate(m, j = x |> ismissing)) ==
        wc("mutate", "ismissing(x)", "ismissing.(x)")
    @test msg(() -> @mutate(m, j = x |> Base.ismissing)) ==
        wc("mutate", "Base.ismissing(x)", "Base.ismissing.(x)")
    @test msg(() -> @mutate(m, j = y |> iszero)) == wc("mutate", "iszero(y)", "iszero.(y)")
    @test msg(() -> @mutate(m, j = x |> isnothing)) ==
        wc("mutate", "isnothing(x)", "isnothing.(x)")
    @test msg(() -> @mutate(m, j = (x + 1) |> ismissing)) ==
        wc("mutate", "ismissing(x + 1)", "ismissing.(x + 1)")
    @test msg(() -> m |> @mutate(j = x |> ismissing)) ==
        wc("mutate", "ismissing(x)", "ismissing.(x)")
    gm = group_by(Table(; g = ["a", "a", "b"], x = [1, 2, missing]), :g)
    @test msg(() -> @where(gm, !(x |> ismissing))) ==
        wc("where", "ismissing(x)", "ismissing.(x)")
    @test msg(() -> @where(gm, x |> ismissing)) ==
        wc("where", "ismissing(x)", "ismissing.(x)")
    # elementwise, a scalar and a lambda parameter are fine
    @test @mutate(m, j = x .|> ismissing).j == [false, true, false]
    @test @mutate(m, j = sum(y) |> ismissing).j == [false, false, false]
    @test @mutate(m, j = map(w -> w |> ismissing, x)).j == [false, true, false]
    @test @mutate(m, j = x |> sum |> ismissing).j == [true, true, true]
    @test @where(gm, !(sum(x) |> ismissing)).g == ["a", "a"]
end

@testset "shadowing, dollar, locals" begin
    revenue = 100.0
    @test @mutate(dt, v = revenue).v == [10.0, 20.0, 5.0]          # the column
    @test @mutate(dt, v = $revenue).v == [100.0, 100.0, 100.0]     # the variable
    @test @where(dt, revenue > 6).date == [1, 2]
    @test nrow(@where(dt, revenue > $revenue)) == 0
    @test @mutate(dt, v = revenue + $revenue).v == [110.0, 120.0, 105.0]
    threshold = 7
    @test @where(dt, revenue > threshold).date == [1, 2]
    @test @where(dt, revenue > $threshold).date == [1, 2]
    @test @where(dt, revenue > $(threshold + 3)).date == [2]
    function inside(t, cut; scale = 1)
        top = 12
        a = @where(t, revenue > cut)
        b = @where(t, revenue < top)
        c = @mutate(t, v = revenue * scale)
        d = (() -> @where(t, revenue > cut))()
        (a.date, b.date, c.v, d.date)
    end
    @test inside(dt, 7; scale = 2) == ([1, 2], [1, 1], [20.0, 40.0, 10.0], [1, 2])
    # defined later: unknown before, a variable after
    function late(t)
        r1 = try @where(t, revenue > later) catch e; e.msg end
        later = 7
        (r1, @where(t, revenue > later).date)
    end
    r1, r2 = late(dt)
    @test startswith(r1, "where: a name is neither a column nor a variable. Got :later.")
    @test r2 == [1, 2]
    # a variable named like an internal
    _mrun = 1; _MSpec = 2; _UNDEF = 3; lam = 4; t = 5
    @test @mutate(dt, v = date + _mrun + _MSpec + _UNDEF + lam + t).v == [16, 17, 16]
    # a variable that is not a plain value
    f(x) = x + 1
    @test @mutate(dt, v = map(f, date)).v == [2, 3, 2]
    @test @mutate(dt, v = f.(date)).v == [2, 3, 2]
    vec = [100, 200, 300]
    @test @mutate(dt, v = date + $vec).v == [101, 202, 301]
    # a column whose name is a Julia function
    c = Table(; sum = [1, 2], count = [3, 4])
    @test @mutate(c, v = sum + count).v == [4, 6]
    @test @summarize(c, v = sum(count)).v == [7]
end

@testset "rows: arrange distinct slice" begin
    @check_macro(arrange(dt, :revenue), @arrange(dt, revenue))
    @check_macro(arrange(dt, desc(:revenue)), @arrange(dt, desc(revenue)))
    @check_macro(arrange(dt, :store, desc(:date)), @arrange(dt, store, desc(date)))
    @check_macro(arrange(dt, desc("revenue")), @arrange(dt, desc("revenue")))
    @check_macro(arrange(dt, :date; by_group = false), @arrange(dt, date; by_group = false))
    @check_macro(arrange(gt, :revenue; by_group = true),
                 @arrange(gt, revenue; by_group = true))
    @check_macro(distinct(dt, :store), @distinct(dt, store))
    @check_macro(distinct(dt, :store; keep_all = true),
                 @distinct(dt, store; keep_all = true))
    @check_macro(distinct(dt, :store, :date), @distinct(dt, store, date))
    @check_macro(distinct(dt, :store, :date), @distinct(dt, [store, date]))
    @check_macro(distinct(dt), @distinct(dt))
    @check_macro(slice(dt, 2:3), @slice(dt, 2:3))
    @check_macro(slice(dt, [3, 1]), @slice(dt, [3, 1]))
    r = [2]
    @check_macro(slice(dt, [2]), @slice(dt, r))
    @check_macro(slice_head(dt; n = 2), @slice_head(dt; n = 2))
    @check_macro(slice_head(dt; n = 2), @slice_head(dt, n = 2))
    k = 1
    @check_macro(slice_tail(dt; n = 1), @slice_tail(dt; n = k))
    @check_macro(slice_min(dt, :revenue; n = 2), @slice_min(dt, revenue; n = 2))
    @check_macro(slice_max(dt, :revenue), @slice_max(dt, revenue))
    @check_macro(slice_max(dt, :revenue; n = 2, with_ties = false),
                 @slice_max(dt, revenue; n = 2, with_ties = false))
    @check_macro(slice_min(gt, :revenue), @slice_min(gt, revenue))
end

@testset "groups: group_by ungroup tally" begin
    y = @check_macro(group_by(dt, :store), @group_by(dt, store))
    @test y isa GroupedTable
    @check_macro(group_by(dt, :store; sort = false), @group_by(dt, store; sort = false))
    @check_macro(group_by(dt, :store, :date), @group_by(dt, store, date))
    @check_macro(group_by(dt, startswith("s")), @group_by(dt, startswith("s")))
    @test @ungroup(gt) === ungroup(gt)
    @test (gt |> @ungroup()) === ungroup(gt)
    @check_macro(tally(dt, :store), @tally(dt, store))
    @check_macro(tally(dt, :store; name = :count), @tally(dt, store; name = :count))
    @check_macro(tally(dt), @tally(dt))
    @check_macro(tally(gt), @tally(gt))
end

struct MacFirstRNG end
Base.rand(::MacFirstRNG, r::UnitRange{Int}) = first(r)

@testset "@slice_sample" begin
    dt = Table(; a = [3, 1, 2], b = ["x", "y", "z"])
    y = @check_macro(slice_sample(dt; n = 2, rng = MacFirstRNG()),
                     @slice_sample(dt; n = 2, rng = MacFirstRNG()))
    @test y.b == ["x", "z"]
    rng = MacFirstRNG()
    @test (dt |> @slice_sample(n = 3, rng = rng, replace = true)).b == ["x", "x", "x"]
    @test msg(() -> @slice_sample(dt; n = 1)) == msg(() -> slice_sample(dt; n = 1))
end

@testset "stored pipe equals the function form's pipe" begin
    r = [1]
    p1 = @slice(r)
    p2 = slice(r)
    r[1] = 3
    @test (dt |> p1).revenue == [10.0]
    @test same_table(dt |> p1, dt |> p2)
    @test msg(() -> @slice_head(n = -1)) == msg(() -> slice_head(n = -1))
    @test msg(() -> @slice_head(n = -1)) ==
        "slice_head: n must be a whole number of 0 or more. Got -1. " *
        "Write, for example, n = 3."
    @test msg(() -> @slice_tail(n = -1)) == msg(() -> slice_tail(n = -1))
    # a pipe with a column reference still waits for the table
    p = @arrange(revenue)
    @test same_table(dt |> p, arrange(dt, :revenue))
end

@testset "keywords are values, never columns (D12)" begin
    c = Table(; x = [3, 1, 2], n = [9, 8, 7], name = ["p", "q", "r"])
    n = 2
    name = :cnt
    @test same_table(@slice_head(c; n = n), slice_head(c; n = 2))
    @test same_table(@slice_head(c; n), slice_head(c; n = 2))
    @test same_table(c |> @slice_head(n = n), slice_head(c; n = 2))
    @test same_table(c |> @slice_head(; n), slice_head(c; n = 2))
    @test same_table(@tally(c, x; name = name), tally(c, :x; name = :cnt))
    @test same_table(@tally(c, x; name), tally(c, :x; name = :cnt))
    @test same_table(c |> @tally(x; name), tally(c, :x; name = :cnt))
    @test names(@tally(c, x; name)) == [:x, :cnt]
end

@testset "a call as first argument is the table when there are more arguments" begin
    nt = (; x = [3, 1, 2], y = ["a", "b", "c"])
    @test same_table(@ungroup(group_by(dt, :store)), dt)
    @test same_table(@slice_head(as_table(nt); n = 1), slice_head(as_table(nt); n = 1))
    @test same_table(@slice_tail(as_table(nt); n = 1), slice_tail(as_table(nt); n = 1))
    @test same_table(@slice(Table(nt), 1:1), slice(Table(nt), 1:1))
    @test same_table(@slice_min(Table(nt), x), slice_min(Table(nt), :x))
    @test same_table(@slice_max(Table(nt), x; n = 2), slice_max(Table(nt), :x; n = 2))
    @test @pull(Table(nt), x) == nt.x
    # the pipe forms stay pipes
    @test @slice(1:2) isa Function
    @test @slice_head(; n = 1) isa Function
    @test @slice_min(x) isa Function
    @test @ungroup() isa Function
    @test same_table(Table(nt) |> @slice(2:3), slice(Table(nt), 2:3))
    @test same_table(Table(nt) |> @slice_min(x), slice_min(Table(nt), :x))
end

@testset "n() in the rows of @slice" begin
    m = "@slice: n() is not available in the rows. Got n(). " *
        "Use slice_tail(t; n = 1) for the last row, or slice_head(t; n = k) " *
        "for the first k rows."
    @test msg(() -> macroexpand(@__MODULE__, :(@slice(dt, n())))) == m
    @test msg(() -> macroexpand(@__MODULE__, :(@slice(n())))) == m
    @test msg(() -> macroexpand(@__MODULE__, :(@slice(dt, 1:n())))) == m
    @test msg(() -> macroexpand(@__MODULE__, :(@slice(dt, [1, n() - 1])))) == m
end

@testset "a table-valued first argument is the table (Q13)" begin
    mk() = dt
    @test same_table(@select(mk(), store), select(dt, :store))
    @test same_table(@select(mk(), :store), select(dt, :store))
    @test same_table(@arrange(mk(), revenue), arrange(dt, :revenue))
    @test same_table(@group_by(mk(), store), group_by(dt, :store))
    @test same_table(@tally(mk()), tally(dt))
    @test same_table(@tally(mk(), store), tally(dt, :store))
    @test same_table(@distinct(mk()), distinct(dt))
    @test same_table(@distinct(mk(), store), distinct(dt, :store))
    @test same_table(@relocate(mk(), revenue), relocate(dt, :revenue))
    @test same_table(@rename(mk(), rev = revenue), rename(dt; rev = :revenue))
    @test same_table(@mutate(mk(), z = revenue * 2),
                     mutate(dt; z = :revenue => (x -> x .* 2)))
    @test @pull(mk(), revenue) == dt.revenue
    @test same_table(@select(mk(), store; r = revenue), select(dt, :store; r = :revenue))
    # a computed picker is not a table: still a pipe
    key = 1
    f(k) = :store
    p = @select(f(key))
    @test p isa Function
    @test same_table(dt |> p, select(dt, :store))
    @test @arrange(f(key)) isa Function
    @test @group_by(f(key)) isa Function
end

@testset "no argument of pull, slice, slice_min, slice_max" begin
    @test msg(() -> @pull()) == msg(() -> pull())
    @test msg(() -> @slice()) == msg(() -> slice())
    @test msg(() -> @slice_min()) == msg(() -> slice_min())
    @test msg(() -> @slice_max()) == msg(() -> slice_max())
    @test msg(() -> @slice_min(; n = 2)) == msg(() -> slice_min(; n = 2))
    @test msg(() -> @pull()) ==
        "pull: a column is required. Got no column. Write pull(t, :a), or t |> pull(:a)."
    @test msg(() -> @slice()) ==
        "slice: rows are required. Got no rows. Write slice(t, 2:3), or t |> slice(2:3)."
end

@testset "@where: a call that returns a table is the table" begin
    mk() = dt
    mkg() = gt
    cond = where(dt, :revenue => each(>(6)))
    @test same_table(@where(mk(), revenue > 6), cond)
    @test same_table(@where(mk(), revenue > 6, store == "A"),
                     where(dt, :revenue => each(>(6)), :store => each(==("A"))))
    @test same_table(@where(mkg(), sum(revenue) > 10), @where(gt, sum(revenue) > 10))
    # evaluated once
    calls = Ref(0)
    cnt() = (calls[] += 1; dt)
    @where(cnt(), revenue > 6)
    @test calls[] == 1
    # a call of a table function is the table, decided when the macro expands
    c = where(dt, :revenue => each(>(6)))
    @test same_table(@where(group_by(dt, :store), revenue > 6),
                     where(group_by(dt, :store), :revenue => each(>(6))))
    @test @where(group_by(dt, :store), revenue > 6) isa GroupedTable
    @test same_table(@where(ungroup(gt), revenue > 6), c)
    @test same_table(@where(Table(dt), revenue > 6), c)
    @test same_table(@where(TableOps.Table(dt), revenue > 6), c)
    @test same_table(@where(TableOps.select(dt, :revenue), revenue > 6),
                     where(select(dt, :revenue), :revenue => each(>(6))))
    @test same_table(@where(mutate(dt; r = :revenue => (r -> r .* 2)), r > 12),
                     where(mutate(dt; r = :revenue => (r -> r .* 2)),
                           :r => each(>(12))))
    @test same_table(@where(group_by(dt, :store), sum(revenue) > 10),
                     @where(gt, sum(revenue) > 10))
    @test same_table(@where(as_table(dt), revenue > 6), c)
    # a pipe into a table function is the table too
    @test same_table(@where(dt |> group_by(:store), sum(revenue) > 10),
                     @where(group_by(dt, :store), sum(revenue) > 10))
    @test same_table(@where(dt |> @group_by(store), sum(revenue) > 10),
                     @where(group_by(dt, :store), sum(revenue) > 10))
    @test @where(dt |> @group_by(store), revenue > 6) isa GroupedTable
    @test @where(dt |> group_by(:store), revenue > 6) isa GroupedTable
    @test same_table(@where(gt |> ungroup, revenue > 6), c)
    @test same_table(@where(dt |> select(:revenue) |> ungroup, revenue > 6),
                     where(select(dt, :revenue), :revenue => each(>(6))))
    # a pipe into a lambda is not known to return a table
    @test @where(dt |> (x -> x), revenue > 6) isa Function
    # any other call is a condition, so the macro gives a function of a table
    @test @where(identity(dt), revenue > 6) isa Function
    # a literal Bool acts as a variable holding it (the function form refuses it)
    @test same_table(@where(dt, true), dt)
    flag = false
    @test nrow(@where(dt, flag)) == 0
    @test nrow(dt |> @where(false)) == 0
end

@testset "@summarize" begin
    y = @check_macro(summarize(gt; total = :revenue => sum),
                     @summarize(gt, total = sum(revenue)))
    @test y.store == ["A", "B"] && y.total == [30.0, 5.0]
    @check_macro(summarize(gt; total = :revenue => sum),
                 @summarise(gt, total = sum(revenue)))
    @check_macro(summarize(gt; n = t -> nrow(t)), @summarize(gt, n = n()))
    @check_macro(summarize(gt; m = :revenue => maximum, f = :date => first,
                           l = :date => last),
                 @summarize(gt, m = maximum(revenue), f = first(date), l = last(date)))
    @check_macro(summarize(gt; s = :revenue => (r -> sum(r) / length(r))),
                 @summarize(gt, s = sum(revenue) / n()))
    @check_macro(summarize(gt; s = [:revenue, :date] => ((r, d) -> sum(r .* d))),
                 @summarize(gt, s = sum(revenue * date)))
    @check_macro(summarize(gt; d = :date => n_distinct),
                 @summarize(gt, d = n_distinct(date)))
    @check_macro(summarize(dt; total = :revenue => sum, n = t -> nrow(t)),
                 @summarize(dt, total = sum(revenue), n = n()))
    @check_macro(summarize(gt; total = :revenue => sum, n = t -> nrow(t)),
                 @summarize(gt, total = sum(revenue), n = n()))
    @test @summarize(gt, n = n()).n == [2, 1]
    @test eltype(@summarize(gt, n = n()).n) == Int
    k = 2
    @test @summarize(gt, v = sum(revenue) * k).v == [60.0, 10.0]
    @test @summarize(gt, v = k).v == [2, 2]
    @test @summarize(gt, v = sum(k)).v == [2, 2]
    @test @summarize(dt, v = n() * k).v == [6]
    @test @summarize(gt, v = n() * k).v == [4, 2]
    # missing values propagate; skipmissing is written by the user
    m = Table(; g = [1, 1, 2], x = [1.0, missing, 3.0])
    mg = group_by(m, :g)
    @test isequal(@summarize(mg, s = sum(x)).s, [missing, 3.0])
    @test @summarize(mg, s = sum(skipmissing(x))).s == [1.0, 3.0]
    # the one-column fast path is used (and nothing else)
    cnt(v) = length(v)
    TableOps.grouped_reduce(::typeof(cnt), col::AbstractVector, gi::TableOps.GroupIndex) =
        fill(-1, gi.ngroups)
    @test @summarize(gt, c = cnt(revenue)).c == [-1, -1]
    @test @summarize(gt, c = cnt(revenue) + 0).c == [2, 1]
    @test @summarize(dt, c = cnt(revenue)).c == [-1]
    # no rows
    e = Table(; g = Int[], x = Float64[])
    @test @summarize(e, n = n(), s = sum(x)) |> t -> (t.n, t.s) == ([0], [0.0])
    ge = group_by(e, :g)
    @test nrow(@summarize(ge, n = n(), s = sum(x))) == 0
    @test @tally(e).n == [0]
    # no columns
    @test (Table() |> @summarize(n = n())).n == [0]
    # a specification needs a name
    x3 = "@summarize: a specification needs a name. Got sum(revenue). " *
        "Write name = sum(revenue). If it is the table, pipe it: " *
        "sum(revenue) |> @summarize(name = ...)."
    @test msg(() -> macroexpand(@__MODULE__, :(@summarize(dt, sum(revenue))))) == x3
    @test msg(() -> macroexpand(@__MODULE__,
        :(@summarize(dt, total = sum(revenue), sum(revenue))))) == x3
    # an unnamed first expression is the table
    @test_throws UndefVarError dt |> @summarize(sum(revenue))
    # n() on two keys
    t2 = Table(; a = [1, 1, 2, 2, 2], b = ["x", "y", "x", "x", "y"], v = [1, 2, 3, 4, 5])
    r2 = @summarize(group_by(t2, :a, :b), n = n(), s = sum(v), m = n() * 10)
    @test r2.a == [1, 1, 2, 2] && r2.b == ["x", "y", "x", "y"]
    @test r2.n == [1, 1, 2, 1] && r2.s == [1, 2, 7, 5] && r2.m == [10, 10, 20, 10]
    # a specification does not read an earlier one
    er(a) = "@summarize: a specification reads an earlier specification. Got $a. " *
        "Specifications are independent, so a bare name cannot read that result. " *
        "Write :$a for the column $a, \$$a for the variable $a, or compute it again."
    @test msg(() -> macroexpand(@__MODULE__,
        :(@summarize(gt, a = sum(revenue), b = a)))) == er("a")
    @test msg(() -> macroexpand(@__MODULE__,
        :(@summarize(a = sum(revenue), b = sum(x) + a)))) == er("a")
    @test msg(() -> macroexpand(@__MODULE__,
        :(@summarize(gt; a = sum(revenue), c = 1, b = sum(a * 2))))) == er("a")
    @test msg(() -> macroexpand(@__MODULE__,
        :(@summarize(gt, a = sum(revenue), b = a)))) == msg(() -> macroexpand(@__MODULE__,
        :(gt |> @summarize(a = sum(revenue), b = a))))
    a = 100
    @test @summarize(gt, a = sum(revenue), b = $a).b == [100, 100]
    @test (gt |> @summarize(a = sum(revenue), b = $a)).b == [100, 100]
    ta = Table(; g = [1, 1, 2], a = [1.0, 2.0, 3.0])
    ra = @summarize(group_by(ta, :g), a = sum(a), b = sum(:a))
    @test ra.a == [3.0, 3.0] && ra.b == [3.0, 3.0]
    # its own name, a lambda parameter, n and a keyword name are not earlier readings
    @test @summarize(dt, revenue = sum(revenue)).revenue == [35.0]
    @test @summarize(gt, a = sum(revenue), b = sum(map(a -> a * 2, revenue))).b ==
        [60.0, 10.0]
    @test @summarize(gt, n = n(), m = n() * 2).m == [4, 2]
    @test @summarize(gt, digits = 1, b = round(sum(revenue) / 3; digits = 2)).b ==
        [10.0, 1.67]
    # mutate is sequential
    @test @mutate(dt, a = revenue * 2, b = a + 1).b == [21.0, 41.0, 11.0]
end

mx(ex) = msg(() -> macroexpand(@__MODULE__, ex))

@testset "grouped input" begin
    @check_macro(mutate(gt; c = :revenue => cumsum), @mutate(gt, c = cumsum(revenue)))
    @test @mutate(gt, k = n()).k == [2, 2, 1]
    @test @mutate(gt, share = revenue / sum(revenue)).share == [1 / 3, 2 / 3, 1.0]
    @test @where(gt, n() > 1).date == [1, 2]
    @test @where(gt, t -> sum(t.revenue) > 10).date == [1, 2]
    @test @where(gt, sum(revenue) > 10).date == [1, 2]
    @test @where(gt, revenue == maximum(revenue)).date == [2, 1]
    @check_macro(select(gt, :store, :revenue), @select(gt, store, revenue))
    @test @select(gt, -date) isa GroupedTable
    @check_macro(rename(gt; rev = :revenue), @rename(gt, rev = revenue))
    @test @pull(gt, revenue) == [10.0, 20.0, 5.0]
    @test gt |> @slice_head(n = 1) |> nrow == 2
end

@testset "tables of other kinds" begin
    nt = (a = [1, 2, 3], b = [4.0, 5.0, 6.0])
    @test @mutate(nt, c = a + b).c == [5.0, 7.0, 9.0]
    @test @where(nt, a > 1).a == [2, 3]
    @test (nt |> @select(b)) isa Table
    rows = [(a = 1, b = 2), (a = 3, b = 4)]
    @test @where(rows, a > 1).b == [4]
    @test @summarize(rows, s = sum(a)).s == [4]
    # a variable that holds a vector is not a table
    v = [1, 2]
    tb = Table(; a = [5, 6])
    @test @slice(tb, v).a == [5, 6]
    @test (tb |> @slice(v)).a == [5, 6]
end

@testset "names with spaces and Unicode" begin
    t = Table(; var"unit price" = [1.0, 2.0], var"größe" = [3, 4], 変数 = [5, 6])
    @test @mutate(t, v = var"unit price" * 2).v == [2.0, 4.0]
    @test @mutate(t, var"new col" = größe + 変数).var"new col" == [8, 10]
    @test @select(t, var"unit price", 変数) |> names == [Symbol("unit price"), :変数]
    @test @summarize(t, s = sum(var"unit price")).s == [3.0]
    @test @where(t, var"unit price" > 1).größe == [4]
    @test @rename(t, a = var"unit price") |> names == [:a, :größe, :変数]
    @test @arrange(t, desc(var"unit price")).größe == [4, 3]
    @test @mutate(t, v = :変数 + 1).v == [6, 7]
    @test msg(() -> @mutate(t, v = :变数 + 1)) ==
        "mutate: column not found. Got :变数. " *
        "Available columns: Symbol(\"unit price\"), :größe, :変数."
end

@testset "nested macros and pipes" begin
    r = dt |> @where(revenue > 6) |> @group_by(store) |>
        @summarize(total = sum(revenue), n = n())
    @test r.store == ["A"] && r.total == [30.0] && r.n == [2]
    r = @summarize(@group_by(@where(dt, revenue > 1), store), n = n())
    @test r.n == [2, 1]
    @test (@mutate(dt, v = (@. revenue + 1))).v == [11.0, 21.0, 6.0]
    @test @mutate(dt, v = revenue .+ 1).v == [11.0, 21.0, 6.0]
    # a first argument that is not a name: pipe form
    @test Table(; a = [1, 2]) |> @where(a > 1) |> nrow == 1
end

@testset "a literal Bool in @where" begin
    # the same path as a variable that holds it
    on, off = true, false
    @test same_table(@where(dt, true), dt)
    @test same_table(@where(dt, true), @where(dt, on))
    @test nrow(@where(dt, false)) == 0 && names(@where(dt, false)) == names(dt)
    @test same_table(@where(dt, false), @where(dt, off))
    @test same_table(dt |> @where(true), dt)
    @test nrow(dt |> @where(false)) == 0
    @test same_table(@where(dt, true), where(dt, Returns(true)))
    @test same_table(@where(dt, revenue > 6, true), @where(dt, revenue > 6))
    @test nrow(@where(dt, revenue > 6, false)) == 0
    # a grouped table keeps every group, or none
    y = @where(gt, true)
    @test y isa GroupedTable && same_table(y, gt)
    y = @where(gt, false)
    @test y isa GroupedTable && nrow(y) == 0 && names(y) == names(dt)
    @test same_table(gt |> @where(true), gt)
    @test nrow(gt |> @where(false)) == 0
    # no columns, no rows
    @test same_table(Table() |> @where(true), Table())
    @test same_table(@where(Table(), false), Table())
    e = Table(; g = Int[], x = Float64[])
    @test same_table(@where(e, true), e)
    # the function form is unchanged
    @test msg(() -> where(dt, true)) ==
        "where: not a valid condition. Got true. Use :flag (a Bool column), " *
        ":col => f, [:a, :b] => f, :col => each(f) or a function of the table such as " *
        "t -> t.x .> 1."
end

@testset "@where on a grouped table with no rows (HAVING)" begin
    e = Table(; g = Int[], x = Float64[])
    g0 = group_by(e, :g)
    y = @where(g0, sum(x) > 3)
    @test y isa GroupedTable && nrow(y) == 0 && names(y) == [:g, :x]
    @test getfield(y, :keys) == getfield(g0, :keys)
    @test eltype(pull(y, :g)) === Int && eltype(pull(y, :x)) === Float64
    @test same_table(y, g0)
    @test same_table(g0 |> @where(sum(x) > 3), g0)
    @test same_table(@where(g0, n() > 0), g0)
    @test same_table(@where(g0, x > 1, sum(x) > 3), g0)
    @test same_table(@where(g0, sum(x) > 3, n() > 1), g0)
    @test same_table(where(g0, t -> sum(t.x) > 3), g0)
    @test same_table(where(g0, :x => each(>(1)), t -> sum(t.x) > 3), g0)
    @test same_table(where(g0, :x => each(>(1))), g0)
    # the conditions run zero times: a reduction of nothing is not reached
    for f in (maximum, minimum, first, last)
        @test same_table(@where(g0, x == f(x)), g0)
    end
    @test same_table(@where(g0, x == extrema(x)[1]), g0)
    @test same_table(where(g0, t -> t.x .== maximum(t.x)), g0)
    g2 = group_by(Table(; a = Int[], b = String[], x = Float64[]), :a, :b)
    @test same_table(@where(g2, x == maximum(x)), g2)
    @test same_table(where(g2, t -> t.x .== maximum(t.x)), g2)
    @test getfield(getfield(@where(g2, x == maximum(x)), :index), :ngroups) == 0
    @test eltype(pull(@where(g2, x == maximum(x)), :b)) === String
    # mistakes in the names still show
    @test msg(() -> @where(g0, zzz > 1)) == "where: a name is neither a column nor a " *
        "variable. Got :zzz. Available columns: :g, :x. " *
        "To use a variable, define it before this call."
    @test msg(() -> where(g0, :zzz => each(>(1)))) ==
        "where: column not found. Got :zzz. Available columns: :g, :x."
    # a table has no groups: a value for the whole table is still an error
    @test msg(() -> @where(e, sum(x) > 3)) ==
        "where: a condition on columns must give one value per row. Got condition 1 " *
        "gave false for 0 rows. Write :x => each(f) to test each value, or a function " *
        "of the table such as t -> … for one value for the whole table."
end

@testset "edge cases" begin
    @test msg(() -> Table() |> @mutate(v = 1)) == msg(() -> mutate(Table(); v = 1))
    @test msg(() -> @mutate(Table(), v = 1)) == msg(() -> mutate(Table(); v = 1))
    e = Table(; g = Int[], x = Float64[])
    r = @mutate(e, v = x + 1, k = n())
    @test eltype(r.v) === Float64 && r.k == Int[]
    ge = group_by(e, :g)
    @test nrow(@mutate(ge, k = n())) == 0
    @test nrow(@where(ge, n() > 0)) == 0
    @test @select(e, x) |> names == [:x]
    one = Table(; x = [1.5])
    @test @summarize(one, s = sum(x), n = n()).n == [1]
    @test @mutate(one, y = x / n()).y == [1.5]
    miss = Table(; x = [missing, missing])
    @test @summarize(miss, n = n()).n == [2]
    @test isequal(@mutate(miss, y = x + 1).y, [missing, missing])
    @test nrow(@where(miss, x > 1)) == 0
    nan = Table(; x = [NaN, 1.0])
    @test @where(nan, x > 0).x == [1.0]
    @test isequal(@where(nan, isnan.(x)).x, [NaN])
    @test @mutate(nan, y = x == x).y == [false, true]
    # === compares whole vectors, so it is refused (D20)
    @test msg(() -> @mutate(nan, y = x === x)) ==
        "mutate: a test on a whole column gives one value, not one per row. " *
        "Got x === x. Write x .=== x to test each value."
    @test @mutate(nan, y = x .=== x).y == [true, true]
    wide = Table(; a = [1], b = [2])
    @test (wide |> @select(a)) |> names == [:a]
    # one-row tables and a single group
    @test @summarize(group_by(one, :x), n = n()).n == [1]
end

@testset "expansion errors" begin
    @test mx(:(@select(dt, store:revenue))) ==
        "@select: a range of columns is not supported. Got store:revenue. Name the " *
        "columns, or use a picker such as startswith(\"a\") or of_type(Int)."
    @test mx(:(@group_by(dt, -a:b))) ==
        "@group_by: a range of columns is not supported. Got -a:b. Name the " *
        "columns, or use a picker such as startswith(\"a\") or of_type(Int)."
    @test mx(:(@arrange(dt, desc(revenue + 1)))) ==
        "@arrange: desc takes a column name. Got desc(revenue + 1). " *
        "Compute the key with mutate first, then sort by its name."
    @test mx(:(@summarize(dt, sum(revenue)))) ==
        "@summarize: a specification needs a name. Got sum(revenue). " *
        "Write name = sum(revenue). If it is the table, pipe it: " *
        "sum(revenue) |> @summarize(name = ...)."
    @test mx(:(@mutate(dt, revenue * 2))) ==
        "@mutate: a specification needs a name. Got revenue * 2. " *
        "Write name = revenue * 2. If it is the table, pipe it: " *
        "revenue * 2 |> @mutate(name = ...)."
    @test mx(:(@mutate(dt, a = 1, a = 2))) ==
        "@mutate: a name is given twice. Got :a. Give each result its own name."
    @test mx(Expr(:macrocall, Symbol("@mutate"), nothing, :dt,
                  Expr(:(=), Expr(:$, :name), 1))) ==
        "@mutate: the left side of = must be a plain name. Got \$name. " *
        "Write name = value, or var\"my name\" = value."
    @test mx(:(@slice_head(dt; n = 1, n = 2))) ==
        "@slice_head: a name is given twice. Got :n. Give each result its own name."
    @test mx(:(@mutate(dt, v = for i in 1:2; end))) ==
        "@mutate: a for statement is not supported in an expression. Got for. " *
        "Use a comprehension or a function, or compute the value before the macro " *
        "and write \$name."
    @test mx(:(@mutate(dt, v = (g(u) = u + 1)))) ==
        "@mutate: a function definition is not supported in an expression. Got g(u). " *
        "Use a comprehension or a function, or compute the value before the macro " *
        "and write \$name."
    @test mx(:(@where(dt, if revenue > 1; true; end))) ==
        "@where: an if without an else is not supported in an expression. Got if. " *
        "Write c ? a : b, with a value for both cases."
    @test mx(:(@where(dt, (@. ismissing(revenue))))) === nothing
    @test mx(:(@mutate(dt, v = sort!(revenue)))) ==
        "@mutate: an expression must not change a name in place. Got sort!(revenue). " *
        "Use the form without ! (sort for sort!), or copy first: t = copy(revenue), " *
        "then sort!(t). If revenue is a variable you mean to change, write \$revenue."
    @test mx(:(@mutate(dt, v = (revenue .+= 1)))) ==
        "@mutate: an expression must not change a name in place. Got revenue .+= 1. " *
        "Write revenue = revenue .+ 1. If revenue is a variable you mean to change, " *
        "write \$revenue."
    @test mx(Meta.parse("@mutate(dt, v = sort!(\$buf))")) === nothing
    @test mx(:(@select(dt; 1 + 2))) ==
        "@select: a keyword must be written name = value. Got 1 + 2. Write name = value."
    @test mx(:(@select(dt; n))) === nothing
    @test mx(:(@select(dt, a))) === nothing
    @test mx(:(@mutate(dt, v = x + 1))) === nothing
end

@testset "run-time errors" begin
    # && of a non-Bool is an error, not a bitwise result (R5)
    @test msg(() -> @where(dt, revenue && true)) ==
        "&&: a condition must be Bool or missing. Got 10.0 of type Float64. " *
        "Use a Bool condition such as x .> 0."
    @test msg(() -> @mutate(dt, j = !date)) ==
        "!: a condition must be Bool or missing. Got 1 of type Int64. " *
        "Use a Bool condition such as x .> 0."
    @test msg(() -> @select(dt, reveneu)) ==
        "select: a name is neither a column nor a variable. Got :reveneu. " *
        "Did you mean :revenue? To use a variable, define it before this call."
    @test msg(() -> @select(dt, store, zzzzzz)) ==
        "select: a name is neither a column nor a variable. Got :zzzzzz. " *
        "Available columns: :store, :date, :revenue. " *
        "To use a variable, define it before this call."
    @test msg(() -> @select(dt, :zzzzzz)) ==
        "select: column not found. Got :zzzzzz. Available columns: :store, :date, :revenue."
    @test msg(() -> @where(dt, reveneu > 1)) ==
        "where: a name is neither a column nor a variable. Got :reveneu. " *
        "Did you mean :revenue? To use a variable, define it before this call."
    @test msg(() -> @summarize(dt, s = sum(reveneu))) ==
        "summarize: a name is neither a column nor a variable. Got :reveneu. " *
        "Did you mean :revenue? To use a variable, define it before this call."
    @test msg(() -> @arrange(dt, reveneu)) ==
        "arrange: a name is neither a column nor a variable. Got :reveneu. " *
        "Did you mean :revenue? To use a variable, define it before this call."
    # the function form's own errors come through unchanged
    @test msg(() -> @where(dt, revenue)) == msg(() -> where(dt, :revenue))
    @test msg(() -> @select(dt, -zzzzzz)) ==
        "select: a name is neither a column nor a variable. Got :zzzzzz. " *
        "Available columns: :store, :date, :revenue. " *
        "To use a variable, define it before this call."
    @test msg(() -> @slice_head(dt; n = -1)) == msg(() -> slice_head(dt; n = -1))
    @test msg(() -> @where(dt, revenue > 1; x = 2)) == msg(() -> where(dt; x = 2))
    @test msg(() -> dt |> @select(zzzzzz)) ==
        "select: a name is neither a column nor a variable. Got :zzzzzz. " *
        "Available columns: :store, :date, :revenue. " *
        "To use a variable, define it before this call."
    @test msg(() -> @select(dt, count)) ==
        "select: a name is not a column. Got :count. Available columns: :store, :date, " *
        ":revenue. To use the function as a predicate, write \$count."
    @test msg(() -> @mutate(dt, j = ismissing(revenue))) ==
        "mutate: a test on a whole column gives one value, not one per row. " *
        "Got ismissing(revenue). Write ismissing.(revenue) to test each value."
    @test msg(() -> dt |> @mutate(j = ismissing(revenue + 1))) ==
        "mutate: a test on a whole column gives one value, not one per row. " *
        "Got ismissing(revenue + 1). Write ismissing.(revenue + 1) to test each value."
    @test msg(() -> @where(gt, Base.isapprox(revenue, 5.0))) ==
        "where: a test on a whole column gives one value, not one per row. Got " *
        "Base.isapprox(revenue, 5.0). Write Base.isapprox.(revenue, 5.0) to test each " *
        "value."
    @test msg(() -> @mutate(dt, j = Base.issingletontype(revenue))) ==
        "mutate: a test on a whole column gives one value, not one per row. Got " *
        "Base.issingletontype(revenue). " *
        "Write Base.issingletontype.(revenue) to test each value."
    @test_throws ArgumentError (5 |> @select(a))
    @test msg(() -> 5 |> @select(a)) == msg(() -> TableOps._table(5, :select))
    # mutate: a group column
    @test msg(() -> @mutate(gt, store = 1)) == msg(() -> mutate(gt; store = 1))
end

@testset "a \$-escaped function that ends in ! is refused" begin
    t = Table(; a = [3.0, 2.0, 1.0], g = [1, 1, 2])
    f! = sort!
    f = sort
    bang(verb) = "$verb: sort! changes its argument, the input table would change. " *
        "Got sort!. Write sort or a function that returns a new vector."
    for (verb, run) in (
            (:mutate, () -> @mutate(t, s = $(sort!)(a))),
            (:mutate, () -> @mutate(t, s = $f!(a))),
            (:mutate, () -> @mutate(t, s = a |> $f!)),
            (:mutate, () -> @mutate(t, s = $f!.(a))),
            (:summarize, () -> @summarize(t, s = first($f!(a)))),
            (:where, () -> @where(t, $f!(a)[1] > 0)),
            (:mutate, () -> @mutate(group_by(t, :g), s = $f!(a))),
            (:summarize, () -> @summarize(group_by(t, :g), s = first($f!(a)))))
        @test msg(run) == bang("@$verb")
        @test t.a == [3.0, 2.0, 1.0]
    end
    @test @mutate(t, s = $(sort)(a)).s == [1.0, 2.0, 3.0]
    @test @mutate(t, s = $f(a)).s == [1.0, 2.0, 3.0]
    @test @mutate(t, s = a |> $f).s == [1.0, 2.0, 3.0]
    @test @mutate(group_by(t, :g), s = $f(a)).s == [2.0, 3.0, 1.0]
    h = x -> x .+ 1
    @test @mutate(t, s = $h(a)).s == [4.0, 3.0, 2.0]
    @test @mutate(t, s = $(identity)(a)).s == [3.0, 2.0, 1.0]
    @test t.a == [3.0, 2.0, 1.0]
end

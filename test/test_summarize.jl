using Test, TableOps, StableRNGs
isdefined(@__MODULE__, :same_table) || include("checks.jl")
isdefined(@__MODULE__, :gf) || (gf(x, f) = getfield(x, f))
isdefined(@__MODULE__, :um) || (um(T) = Union{Missing,T})

tg = Table(; g = ["b", "a", "b", "a", "b"], x = [1, 2, 3, 4, 5])
gx = group_by(tg, :g)

const S1END = " Reduce it, for example with sum or first, or use mutate to keep one " *
    "value per row."

@testset "summarize" begin
    r = summarize(gx; total = :x => sum)
    @test r isa Table && r.g == ["a", "b"] && r.total == [6, 9]
    @test names(r) == [:g, :total]
    @test eltype(r.g) == String && eltype(r.total) == Int
    r = summarize(gx; n = :x => length, mx = :x => maximum, mn = :x => minimum)
    @test r.n == [2, 3] && r.mx == [4, 5] && r.mn == [2, 1]
    @test names(r) == [:g, :n, :mx, :mn]
    @test summarize(gx; k = t -> nrow(t)).k == [2, 3]
    @test summarize(gx; k = t -> t.x[1]).k == [2, 1]
    @test summarize(gx; d = [:x, :g] => (x, g) -> sum(x) / length(g)).d == [3.0, 3.0]
    @test summarize(gx; c = 1).c == [1, 1] && summarize(gx; c = "k").c == ["k", "k"]
    @test summarize(gx; m = :x => (x -> sum(x) / length(x))).m == [3.0, 3.0]
    @test summarize(gx; f = :x => first, l = :x => last).f == [2, 1]
    @test summarize(gx; f = :x => first, l = :x => last).l == [4, 5]
    r = summarize(gx; m = :x => (x -> sum(x) > 6 ? 1 : missing))
    @test isequal(r.m, [missing, 1]) && eltype(r.m) == Union{Missing,Int}
    @test eltype(summarize(gx; m = :x => (x -> sum(x) > 0 ? 1 : missing)).m) == Int
    @test eltype(summarize(gx; m = :x => (x -> missing)).m) == Missing
    @test eltype(summarize(gx; m = :x => (x -> NaN)).m) == Float64
    @test eltype(summarize(gx; m = :x => (x -> "s")).m) == String
    @test eltype(summarize(gx; m = :x => (x -> :s)).m) == Symbol
    gm = group_by(Table(; k = um(Int)[2, missing, 1, missing], v = [1, 2, 3, 4]), :k)
    r = summarize(gm; s = :v => (v -> sum(v)))
    @test isequal(r.k, [1, 2, missing]) && r.s == [3, 1, 6]
    @test eltype(r.k) == Union{Missing,Int}
    gn = group_by(Table(; k = um(Int)[2, 1, 1], v = [1, 2, 3]), :k)
    r = summarize(gn; s = :v => (v -> sum(v)))
    @test r.k == [1, 2] && eltype(r.k) == Union{Missing,Int}
    gz = group_by(Table(; k = [-0.0, 0.0, 0.0], v = [1, 2, 3]), :k)
    r = summarize(gz; s = :v => (v -> sum(v)))
    @test r.s == [6] && signbit(r.k[1])
    gnan = group_by(Table(; k = [NaN, 1.0, NaN], v = [1, 2, 3]), :k)
    r = summarize(gnan; s = :v => (v -> sum(v)))
    @test isequal(r.k, [1.0, NaN]) && r.s == [2, 4]
    g2 = group_by(Table(; a = [2, 1, 2, 1], b = ["x", "y", "y", "y"], v = [1, 2, 3, 4]),
                  :a, :b)
    r = summarize(g2; s = :v => (v -> sum(v)))
    @test r.a == [1, 2, 2] && r.b == ["y", "x", "y"] && r.s == [6, 1, 3]
    @test names(r) == [:a, :b, :s]
    gf1 = group_by(Table(; a = [2, 1, 2], v = [1, 2, 3]), :a; sort = false)
    r = summarize(gf1; s = :v => (v -> sum(v)))
    @test r.a == [2, 1] && r.s == [4, 2]
    r = summarize(group_by(Table(; a = [7, 7], v = [1, 2]), :a); s = :v => (v -> sum(v)))
    @test r.a == [7] && r.s == [3]
    r = summarize(group_by(Table(; a = [7], v = [5]), :a); s = :v => (v -> sum(v)))
    @test r.a == [7] && r.s == [5] && nrow(r) == 1
    gam = group_by(Table(; g = [1, 1, 2], x = [missing, missing, missing]), :g)
    r = summarize(gam; s = :x => (x -> sum(x)), n = :x => (x -> count(ismissing, x)))
    @test eltype(r.s) == Missing && r.n == [2, 1]
    gnf = group_by(Table(; g = [1, 1, 2], x = [NaN, 1.0, 2.0]), :g)
    r = summarize(gnf; m = :x => (x -> maximum(x)))
    @test isequal(r.m, [NaN, 2.0]) && eltype(r.m) == Float64
    r = summarize(tg; total = :x => (x -> sum(x)), n = :x => (x -> length(x)))
    @test r isa Table && r.total == [15] && r.n == [5] && names(r) == [:total, :n]
    @test summarize(Table(; x = Int[]); n = :x => (x -> length(x))).n == [0]
    @test summarize(Table(); n = 1).n == [1]
    @test summarize(Table(; x = [4]); n = :x => (x -> sum(x))).n == [4]
    @test summarize((a = [1, 2],); n = :a => (a -> length(a))).n == [2]
    @test summarize([(a = 1,), (a = 2,)]; n = :a => (a -> sum(a))).n == [3]
    gnt = group_by((g = [1, 1, 2], x = [1, 2, 3]), :g)
    @test summarize(gnt; s = :x => (x -> sum(x))).s == [3, 3]
    z0 = group_by(Table(; a = Int[], x = Int[]), :a)
    r = summarize(z0; s = :x => (x -> sum(x)))
    @test nrow(r) == 0 && eltype(r.a) == Int && eltype(r.s) == Missing
    @test names(r) == [:a, :s]
    r = summarize(where(gx, :x => each(>(100))); s = :x => (x -> sum(x)))
    @test nrow(r) == 0 && names(r) == [:g, :s] && eltype(r.g) == String
    r = summarize(group_by(Table(; a = um(Int)[], x = Int[]), :a); c = 1, f = t -> 2)
    @test nrow(r) == 0 && eltype(r.a) == Union{Missing,Int}
    @test eltype(r.c) == Missing && eltype(r.f) == Missing
    gu = group_by(Table(; 組 = ["a", "b", "a"], var"unit price" = [1, 2, 3]), :組)
    r = summarize(gu; var"total price" = Symbol("unit price") => (x -> sum(x)))
    @test names(r) == [:組, Symbol("total price")] && r.var"total price" == [4, 2]
    r = summarize(gu; 合計 = "unit price" => (x -> sum(x)))
    @test names(r) == [:組, :合計] && r.合計 == [4, 2]
    @test summarise === summarize
    @test same_table(check_forms_agree(summarize, gx; total = :x => sum),
                     summarize(gx; total = :x => sum))
    @test same_table(gx |> summarize(total = :x => sum), summarize(gx; total = :x => sum))
    @test same_table(tg |> summarize(total = :x => sum), summarize(tg; total = :x => sum))
    @test same_table(summarise(gx; total = :x => sum), summarize(gx; total = :x => sum))
    check_input_unchanged(x -> summarize(group_by(x, :g); s = :x => (x -> sum(x))), tg)
    check_input_unchanged(x -> summarize(x; s = :x => (x -> sum(x))), tg)
    check_grouped_input_unchanged(g -> summarize(g; s = :x => (x -> sum(x))), gx)
    check_grouped_input_unchanged(g -> summarize(g; t = t -> sum(t.x)), gx)
    check_concrete_eltypes(summarize(gx; s = :x => (x -> sum(x)), m = :x => (x -> missing)))
    check_concrete_eltypes(summarize(z0; s = :x => (x -> sum(x))))
    # a function that changes its view changes only a copy
    summarize(gx; s = :x => (x -> (x[1] = 100; 1)))
    @test tg.x == [1, 2, 3, 4, 5]
    summarize(tg; s = :x => (x -> (x[1] = 100; 1)))
    @test tg.x == [1, 2, 3, 4, 5]
    r = summarize(gx; s = :x => (x -> sum(x)))
    @test r.g !== gf(tg, :columns)[1]
end

@testset "summarize errors" begin
    @test msg(() -> summarize(gx; v = :x => (x -> x))) ==
        "summarize: a result must be a single value per group. Got v gave a vector of 2 " *
        "values in group g = \"a\"." * S1END
    @test msg(() -> summarize(gx; v = :x => (x -> x[1:1]))) ==
        "summarize: a result must be a single value per group. Got v gave a vector of 1 " *
        "value in group g = \"a\"." * S1END
    @test msg(() -> summarize(gx; v = :x => (x -> x[1:0]))) ==
        "summarize: a result must be a single value per group. Got v gave a vector of 0 " *
        "values in group g = \"a\"." * S1END
    @test msg(() -> summarize(tg; v = :x => (x -> x))) ==
        "summarize: a result must be a single value per group. Got v gave a vector of 5 " *
        "values." * S1END
    @test msg(() -> summarize(gx; v = t -> t)) ==
        "summarize: a result must be a single value per group. Got v gave a table in " *
        "group g = \"a\"." * S1END
    @test msg(() -> summarize(gx; v = t -> (a = [1],))) ==
        "summarize: a result must be a single value per group. Got v gave a table in " *
        "group g = \"a\"." * S1END
    @test msg(() -> summarize(gx; v = :x)) == msg(() -> summarize(gx; v = :x => (x -> x)))
    @test msg(() -> summarize(gx; v = [1, 2])) ==
        "summarize: a result must be a single value per group. Got v gave a vector of 2 " *
        "values." * S1END
    @test msg(() -> summarize(gx; v = :x => each(x -> x))) ==
        msg(() -> summarize(gx; v = :x => (x -> x)))
    zc = summarize(gx; z = :x => (x -> sum(x) > 6 ? 1 : 1.5)).z
    @test zc == [1.5, 1.0] && zc isa Vector{Float64}
    gk1 = group_by(Table(; k = um(Int)[1, missing], x = [1, 2]), :k)
    @test msg(() -> summarize(gk1; z = :x => (x -> x[1] == 1 ? 1 : "a"))) ==
        "summarize: a column mixes element types. Got z holds Int64 in group k = 1 " *
        "and String in group k = missing. " *
        "Give the column one element type, for example by converting the values."
    @test msg(() -> summarize(gk1; z = :x => (x -> x[1] == 1 ? missing : "a"))) === nothing
    @test msg(() -> summarize(group_by(tg, "g"); g = :x => sum)) ==
        "summarize: a result column has the name of a group column. Got :g. " *
        "Give the result another name, for example total = ..., or call ungroup first."
    for f in (x -> (i for i in x), x -> Set(x), x -> reshape(x, 1, :),
              x -> skipmissing(x))
        m = msg(() -> summarize(gx; z = :x => f))
        @test startswith(m, "summarize: a result must be a single value per group. " *
                            "Got z gave a ")
        @test occursin(" in group g = \"a\".", m) && endswith(m, S1END)
    end
    tup = ntuple(i -> iseven(i) ? 1 : 1.0, 30)
    long = string(typeof(tup))
    @test length(long) > 60
    @test msg(() -> summarize(gx; z = :x => (x -> tup))) ==
        "summarize: a result must be a single value per group. Got z gave a value of " *
        "type " * first(long, 59) * "… in group g = \"a\"." * S1END
    @test msg(() -> summarize(gx; z = :x => (x -> (1, 2)))) ==
        "summarize: a result must be a single value per group. Got z gave a value of " *
        "type Tuple{Int64, Int64} in group g = \"a\"." * S1END
    @test msg(() -> summarize(gx; z = :x => (x -> Dict(1 => 2)))) ==
        "summarize: a result must be a single value per group. Got z gave a value of " *
        "type Dict{Int64, Int64} in group g = \"a\"." * S1END
    @test msg(() -> summarize(gx; z = :x => (x -> nothing))) ==
        "summarize: a function returned nothing for z. Got nothing. " *
        "Return a value; use missing for an absent one."
    @test msg(() -> summarize(gx; g = :x => sum)) ==
        "summarize: a result column has the name of a group column. Got :g. " *
        "Give the result another name, for example total = ..., or call ungroup first."
    @test msg(() -> summarize(group_by(tg, :g, :x); x = :x => sum)) ==
        "summarize: a result column has the name of a group column. Got :x. " *
        "Give the result another name, for example total = ..., or call ungroup first."
    @test msg(() -> summarize(gx)) ==
        "summarize: no summaries. Got no specifications. " *
        "Write name = :col => f, for example summarize(t; total = :x => sum)."
    @test msg(() -> summarize(tg)) == msg(() -> summarize(gx))
    @test msg(() -> summarize()) == msg(() -> summarize(gx))
    @test msg(() -> summarize(Table(; x = Int[]))) == msg(() -> summarize(gx))
    @test msg(() -> summarize(gx, :x => sum)) ==
        "summarize: a column specification needs a name. Got :x => sum. " *
        "Write name = :x => sum."
    @test msg(() -> summarize(gx; z = :zz => sum)) ==
        "summarize: column not found. Got :zz. Available columns: :g, :x."
    @test msg(() -> summarize(tg; z = :zz => sum)) ==
        msg(() -> summarize(gx; z = :zz => sum))
    @test msg(() -> summarize(gx; z = [:x, :zz] => (x, y) -> 1)) ==
        msg(() -> summarize(gx; z = :zz => sum))
    @test msg(() -> summarize(gx; z = :x => 5)) ==
        "summarize: the right side of => must be a function or each(f). Got 5. " *
        "Write :a => f, where f takes whole columns, or :a => each(f) to apply f to " *
        "each element."
    @test msg(() -> summarize(gx; z = 5 => sum)) ==
        "summarize: the left side of => must be a column name or a non-empty vector of " *
        "names. Got 5. Write :a => f or [:a, :b] => f."
    @test msg(() -> summarize(gx; z = (1, 2))) ==
        "summarize: a result must be a single value per group. Got z gave a value of " *
        "type Tuple{Int64, Int64}." * S1END
    @test msg(() -> summarize(gx; z = [1])) ==
        "summarize: a result must be a single value per group. Got z gave a vector of " *
        "1 value." * S1END
    @test msg(() -> summarize(gx; z = [1, 2, 3])) ==
        "summarize: a result must be a single value per group. Got z gave a vector of " *
        "3 values." * S1END
    @test msg(() -> summarize(gx; z = Table(; a = [1]))) ==
        "summarize: a result must be a single value per group. Got z gave a table." *
        S1END
    @test msg(() -> summarize(tg; z = (1, 2))) == msg(() -> summarize(gx; z = (1, 2)))
    @test msg(() -> summarize(z = [1])) == msg(() -> summarize(gx; z = [1]))
    zm = summarize(gx; z = missing)
    @test isequal(zm.z, [missing, missing])
    @test eltype(zm.z) == Missing
    nothingmsg = "summarize: a function returned nothing for z. Got nothing. " *
        "Return a value; use missing for an absent one."
    @test msg(() -> summarize(gx; z = nothing)) == nothingmsg
    @test msg(() -> summarize(z = nothing)) == nothingmsg
    @test msg(() -> summarize(gx; z = 1:2)) ==
        "summarize: a result must be a single value per group. Got z gave a vector of " *
        "2 values." * S1END
    @test msg(() -> mutate(gx; z = (1, 2))) ==
        "mutate: a value must be a single value or a vector. Got (1, 2). " *
        "Pass a vector with one value per row (collect a generator first), " *
        "or wrap the value in a vector: name = [x]."
    @test msg(() -> summarize(5)) ==
        "summarize: the first argument is neither a table nor a column specification. " *
        "Got 5. Pass a table, or specifications such as summarize(total = :x => sum) " *
        "for the pipe form."
    @test msg(() -> summarize(5, :x => sum)) == msg(() -> summarize(5))
    @test msg(() -> summarize("tg"; s = :x => sum)) ==
        "summarize: the first argument is neither a table nor a column specification. " *
        "Got \"tg\". Pass a table, or specifications such as " *
        "summarize(total = :x => sum) for the pipe form."
    @test msg(() -> summarize(gx, 5)) ==
        "summarize: not a valid column specification. Got 5. " *
        "Use :col, :col => f, [:a, :b] => f, :col => each(f), name = :col, " *
        "name = value or name = t -> …."
    @test msg(() -> 5 |> summarize(s = :x => sum)) ==
        "summarize: input is not a Tables.jl table. Got Int64. Pass a NamedTuple of " *
        "vectors, a vector of NamedTuples or another Tables.jl table; collect a " *
        "generator first: Table(collect(x))."
    @test msg(() -> summarize(Table(; x = Int[]); m = :x => (x -> maximum(x)))) ==
        "summarize: a function failed on a table with no rows. Got m on x. " *
        "Reducers such as maximum take an initial value, for example " *
        ":x => (x -> maximum(x; init = 0)); or make sure the table has rows."
    @test msg(() -> summarize(Table(; x = Int[]); m = t -> first(t.x))) ==
        "summarize: a function failed on a table with no rows. " *
        "Got m (a function of the table). Reducers such as maximum take an initial " *
        "value, for example :x => (x -> maximum(x; init = 0)); " *
        "or make sure the table has rows."
    @test msg(() -> summarize(Table(; x = Int[], y = Int[]);
                              m = [:x, :y] => (x, y) -> first(x))) ==
        "summarize: a function failed on a table with no rows. Got m on x, y. " *
        "Reducers such as maximum take an initial value, for example " *
        ":x => (x -> maximum(x; init = 0)); or make sure the table has rows."
    @test summarize(Table(; x = Int[]); m = :x => (x -> maximum(x; init = 0))).m == [0]
    @test_throws ErrorException summarize(Table(; x = Int[]);
                                          m = :x => (x -> error("boom")))
    # our own checks are not turned into the empty-table error
    @test msg(() -> summarize(Table(; x = Int[]); v = :x => (x -> x))) ==
        "summarize: a result must be a single value per group. Got v gave a vector of 0 " *
        "values." * S1END
    @test msg(() -> summarize(Table(; x = Int[]); v = :x => (x -> nothing))) ==
        "summarize: a function returned nothing for v. Got nothing. " *
        "Return a value; use missing for an absent one."
    # a non-empty table passes the function's own error through
    @test_throws ArgumentError summarize(tg; m = :x => (x -> parse(Int, "x")))
    @test_throws ArgumentError summarize(gx; m = :x => (x -> parse(Int, "x")))
    @test_throws MethodError summarize(tg; m = :x => (x -> nothing + 1))
    @test_throws BoundsError summarize(tg; m = :x => (x -> first(Int[])))
    @test_throws ErrorException summarize(gx; m = :x => (x -> error("boom")))
    for f in (x -> parse(Int, "x"), x -> nothing + 1, x -> first(Int[]))
        @test msg(() -> summarize(Table(; x = Int[]); m = :x => f)) ==
            msg(() -> summarize(Table(; x = Int[]); m = :x => (x -> maximum(x))))
    end
    @test summarize(group_by(Table(; a = Int[], x = Int[]), :a);
                    m = :x => (x -> error("never"))) isa Table
end

mysum(x) = sum(x)
mybad(x) = sum(x)
TableOps.grouped_reduce(::typeof(mysum), col::AbstractVector{Int},
                        gi::TableOps.GroupIndex) = [100 * g for g in 1:gi.ngroups]
TableOps.grouped_reduce(::typeof(mybad), col::AbstractVector{Int},
                        gi::TableOps.GroupIndex) = [1, 2, 3]
myvec(x) = sum(x)
TableOps.grouped_reduce(::typeof(myvec), col::AbstractVector{Int},
                        gi::TableOps.GroupIndex) = view([7, 8, 9], 1:gi.ngroups)
mymiss(x) = sum(x)
TableOps.grouped_reduce(::typeof(mymiss), col::AbstractVector{Int},
                        gi::TableOps.GroupIndex) =
    Union{Missing,Int}[g for g in 1:gi.ngroups]
mymissall(x) = sum(x)
TableOps.grouped_reduce(::typeof(mymissall), col::AbstractVector{Int},
                        gi::TableOps.GroupIndex) = um(Int)[missing for _ in 1:gi.ngroups]
myany(x) = sum(x)
TableOps.grouped_reduce(::typeof(myany), col::AbstractVector{Int},
                        gi::TableOps.GroupIndex) = Any[g for g in 1:gi.ngroups]
mymix(x) = sum(x)
TableOps.grouped_reduce(::typeof(mymix), col::AbstractVector{Int},
                        gi::TableOps.GroupIndex) = Any[1, 1.5]
mysum2(x) = sum(x)
function TableOps.grouped_reduce(::typeof(mysum2), col::AbstractVector{Int},
                                 gi::TableOps.GroupIndex)
    [sum(col[gi.perm[gi.starts[g]:gi.starts[g + 1] - 1]]) for g in 1:gi.ngroups]
end
mymisssum6(x) = sum(x)
function TableOps.grouped_reduce(::typeof(mymisssum6), col::AbstractVector{Int},
                                 gi::TableOps.GroupIndex)
    s = TableOps.grouped_reduce(mysum2, col, gi)
    um(Int)[v > 6 ? missing : v for v in s]
end
mynomiss(x) = sum(x)
function TableOps.grouped_reduce(::typeof(mynomiss), col::AbstractVector{Int},
                                 gi::TableOps.GroupIndex)
    um(Int)[v for v in TableOps.grouped_reduce(mysum2, col, gi)]
end
myself(x) = sum(x)
TableOps.grouped_reduce(::typeof(myself), col::AbstractVector{Int},
                        gi::TableOps.GroupIndex) = col
const PROBE = isdefined(@__MODULE__, :PROBE) ? PROBE : Ref{Any}(nothing)
myprobe(x) = sum(x)
function TableOps.grouped_reduce(::typeof(myprobe), col::AbstractVector{Int},
                                 gi::TableOps.GroupIndex)
    PROBE[] = (col, gi)
    [1 for _ in 1:gi.ngroups]
end
mynone(x) = sum(x)
TableOps.grouped_reduce(::typeof(mynone), col::AbstractVector, gi::TableOps.GroupIndex) =
    nothing

# A user grouped_reduce that returns a fixed vector.
struct FixedReduce{V} <: Function
    v::V
end
(f::FixedReduce)(x) = sum(x)
TableOps.grouped_reduce(f::FixedReduce, col::AbstractVector{Int},
                        gi::TableOps.GroupIndex) = f.v

@testset "summarize: types combine across groups" begin
    g2 = group_by(Table(; g = ["a", "b"], x = [1, 2]), :g)
    g3 = group_by(Table(; g = ["a", "b", "c"], x = [1, 2, 3]), :g)
    # the same function in five ways to run it
    typed(a, b) = summarize(g2; z = :x => (x -> x[1] == 1 ? a : b)).z
    multi(a, b) = summarize(g2; z = [:x, :g] => ((x, g) -> x[1] == 1 ? a : b)).z
    tbl(a, b) = summarize(g2; z = t -> t.x[1] == 1 ? a : b).z
    fast(a, b) = summarize(g2; z = :x => FixedReduce(Any[a, b])).z
    fastu(a, b) = summarize(g2; z = :x => FixedReduce(Union{typeof(a),typeof(b)}[a, b])).z
    forms = (typed, multi, tbl, fast, fastu)
    three(a, b, c) = summarize(g3; z = :x => (x -> x[1] == 1 ? a : x[1] == 2 ? b : c)).z
    three2(a, b, c) = summarize(g3;
        z = [:x, :g] => ((x, g) -> x[1] == 1 ? a : x[1] == 2 ? b : c)).z
    three3(a, b, c) = summarize(g3; z = :x => FixedReduce(Any[a, b, c])).z
    err(v, g) = "summarize: an integer has no exact Float64 value. Got z holds $v in " *
        "group g = \"$g\". Convert the values yourself, or return only integers or " *
        "only floats. Float64 holds every integer up to 2^53."
    mixed(S, g1, U, g2) = "summarize: a column mixes element types. Got z holds $S in " *
        "group g = \"$g1\" and $U in group g = \"$g2\". Give the column one element " *
        "type, for example by converting the values."
    cases = ((1, 2.5, Float64), (Int32(1), Float32(2.5), Float64),
             (Int8(1), 2, Int64), (UInt8(1), Int8(-2), Int16),
             (UInt32(1), Int64(-2), Int64), (UInt64(1), Int64(-2), Int128),
             (UInt64(1), UInt8(2), UInt64), (UInt64(1), 2.5, Float64),
             (Float32(1), 2.5, Float64), (Float16(1), Float32(2.5), Float32))
    for (a, b, T) in cases, (p, q) in ((a, b), (b, a)), f in forms
        z = f(p, q)
        @test eltype(z) === T && z[1] == p && z[2] == q
    end
    for f in (three, three2, three3)
        @test f(1, 2.5, Int8(3)) == [1.0, 2.5, 3.0] && eltype(f(1, 2.5, Int8(3))) == Float64
        @test isequal(f(missing, 1, 2.5), [missing, 1.0, 2.5])
        @test eltype(f(missing, 1, 2.5)) == um(Float64)
        @test isequal(f(1, missing, 2.5), [1.0, missing, 2.5])
        @test isequal(f(1, 2.5, missing), [1.0, 2.5, missing])
        @test eltype(f(1, 2.5, missing)) == um(Float64)
        @test eltype(f(Int8(1), Int16(2), Int32(3))) === Int32
        @test msg(() -> f(missing, 1, "a")) == mixed("Int64", "b", "String", "c")
        @test msg(() -> f(1, 2.5, true)) == mixed("Int64", "a", "Bool", "c")
        @test msg(() -> f(2^53, 2.5, 2^53 + 1)) == err("9007199254740993", "c")
        @test msg(() -> f(2^53 + 1, missing, 1.5)) == err("9007199254740993", "a")
        @test msg(() -> f(1.5, 1, 2^53 + 1)) == err("9007199254740993", "c")
    end
    # each message names the type its group holds
    for f in (three, three2, three3)
        @test msg(() -> f(Int8(1), Float32(2.5), "a")) == mixed("Int8", "a", "String", "c")
        @test msg(() -> f(Int8(1), UInt8(2), "a")) == mixed("Int8", "a", "String", "c")
        @test msg(() -> f(Float32(1), Int8(2), "a")) == mixed("Float32", "a", "String", "c")
    end
    # the result does not depend on the order of the groups
    perms = ((1, 2, 3), (1, 3, 2), (2, 1, 3), (2, 3, 1), (3, 1, 2), (3, 2, 1))
    for f in (three, three2, three3),
        p in ((UInt128, Float64, Int8), (Int8, UInt8, Int64), (Float32, Int16, Float16),
              (UInt64, Int8, Int16))
        rs = [f((p[i](1) for i in q)...) for q in perms]
        @test all(r -> r == rs[1] && eltype(r) === eltype(rs[1]), rs)
    end
    for f in forms
        @test f(2^53 + 2, 1.5)[1] === 9007199254740994.0
        for (a, b) in ((typemin(Int8), typemax(UInt64)), (typemax(UInt64), typemin(Int64)),
                       (typemax(UInt128), typemax(UInt8)),
                       (typemin(Int128), typemax(UInt64)),
                       (typemin(Int16), typemax(Int64)), (typemax(Int32), typemin(Int8)))
            z = f(a, b)
            @test z[1] == a && z[2] == b
        end
    end
    for f in forms
        @test msg(() -> f(true, 1)) == mixed("Bool", "a", "Int64", "b")
        @test msg(() -> f(1, true)) == mixed("Int64", "a", "Bool", "b")
        @test msg(() -> f(2.5, "s")) == mixed("Float64", "a", "String", "b")
        @test msg(() -> f(1//2, 1)) == mixed("Rational{Int64}", "a", "Int64", "b")
        @test msg(() -> f(big(1.5), 2.5)) == mixed("BigFloat", "a", "Float64", "b")
        @test msg(() -> f(1 + 2im, 1)) == mixed("Complex{Int64}", "a", "Int64", "b")
        @test msg(() -> f(π, 1.0)) == mixed(string(typeof(π)), "a", "Float64", "b")
        @test signbit(f(1, -0.0)[2]) && !signbit(f(1, -0.0)[1])
        @test isequal(f(NaN, 1), [NaN, 1.0])
        @test msg(() -> f(UInt128(1), Int8(-2))) == mixed("UInt128", "a", "Int8", "b")
        @test f(2^53, 1.5)[1] === 9007199254740992.0 && f(1.5, -2^53)[2] === -2.0^53
        @test msg(() -> f(2^53 + 1, 1.5)) == err("9007199254740993", "a")
        @test msg(() -> f(1.5, 2^53 + 1)) == err("9007199254740993", "b")
        @test msg(() -> f(-2^53 - 1, 1.5)) == err("-9007199254740993", "a")
        @test msg(() -> f(typemax(Int), 1.5)) == err("9223372036854775807", "a")
        @test msg(() -> f(UInt64(2)^53 + 1, 1.5)) == err("9007199254740993", "a")
        @test f(2^53 + 1, Int8(1)) == [2^53 + 1, 1]
        @test f(Int32(16777217), Float32(1.5))[1] === 16777217.0
    end
    # the order of groups in the table
    zr = summarize(gx; z = :x => (x -> sum(x) > 6 ? 1 : 2.5))
    @test names(zr) == [:g, :z] && zr.z == [2.5, 1.0] && zr.z isa Vector{Float64}
    fz = :x => (x -> sum(x) > 6 ? 1 : 2.5)
    @test same_table(check_forms_agree(summarize, gx; z = fz), zr)
    check_grouped_input_unchanged(g -> summarize(g; z = :x => (x -> sum(x) > 6 ? 1 : 2.5)),
                                  gx)
    check_concrete_eltypes(zr)
    # no groups
    z0 = group_by(Table(; a = Int[], x = Int[]), :a)
    @test summarize(z0; z = :x => (x -> 1)).z isa Vector{Missing}
    @test TableOps._unifytype(:summarize, :z, Type[], nothing) === Missing
    @test TableOps._unifyparts(:z, Any[], nothing) isa Vector{Missing}
    @test TableOps._unifyparts(:z, Any[1, 2.5, missing], g3) isa
          Vector{Union{Missing,Float64}}
    @test TableOps._fastnarrow(:z, Any[1, 2.5], g2) == [1.0, 2.5]
    @test msg(() -> TableOps._fastnarrow(:z, Any[1, 2^53 + 1, 2.5], g3)) ==
        err("9007199254740993", "b")
end

@testset "grouped_reduce contract" begin
    gi = TableOps.GroupIndex([2, 1, 2, 1, 2], 2)
    @test grouped_reduce(x -> sum(x), [1, 2, 3], gi) === nothing
    @test grouped_reduce(mysum, ["a"], gi) === nothing
    @test grouped_reduce(mysum, [1, 2, 3, 4, 5], gi) == [100, 200]
    @test grouped_reduce(identity, [1, 2, 3, 4, 5], gi) === nothing
    @test grouped_reduce(each(sum), [1, 2, 3, 4, 5], gi) === nothing
    @test summarize(gx; s = :x => mysum).s == [100, 200]
    @test summarize(gx; s = :x => (x -> mysum(x))).s == [6, 9]
    @test summarize(gx; s = [:x, :x] => (a, b) -> sum(a)).s == [6, 9]
    @test summarize(gx; s = [:x] => mysum).s == [100, 200]
    @test summarize(tg; s = :x => mysum).s == [100]
    @test summarize(gx; s = :x => mynone).s == [6, 9]
    r = summarize(gx; s = :x => mysum, t = :x => (x -> sum(x)))
    @test r.s == [100, 200] && r.t == [6, 9] && names(r) == [:g, :s, :t]
    @test summarize(gx; s = :x => myvec).s isa Vector{Int}
    @test summarize(gx; s = :x => myvec).s == [7, 8]
    r = summarize(gx; s = :x => mymiss)
    @test r.s == [1, 2] && eltype(r.s) == Int
    @test msg(() -> summarize(gx; s = :x => mybad)) ==
        "summarize: grouped_reduce returned the wrong number of values. " *
        "Got 3 values for 2 groups. " *
        "Return one value per group, or return nothing for no fast path."
    @test msg(() -> summarize(tg; s = :x => mybad)) ==
        "summarize: grouped_reduce returned the wrong number of values. " *
        "Got 3 values for 1 group. " *
        "Return one value per group, or return nothing for no fast path."
    @test msg(() -> summarize(group_by(Table(; a = Int[], x = Int[]), :a);
                              s = :x => mybad)) ==
        "summarize: grouped_reduce returned the wrong number of values. " *
        "Got 3 values for 0 groups. " *
        "Return one value per group, or return nothing for no fast path."
    z0 = group_by(Table(; a = Int[], x = Int[]), :a)
    @test summarize(z0; s = :x => mysum).s == Int[]
    @test eltype(summarize(z0; s = :x => mysum).s) == Int
    # the result is narrowed as the generic path narrows it
    r = summarize(gx; s = :x => mymissall)
    @test r.s isa Vector{Missing} && length(r.s) == 2
    @test summarize(gx; s = :x => myany).s isa Vector{Int}
    @test summarize(gx; s = :x => myany).s == [1, 2]
    @test summarize(gx; s = :x => mymix).s == [1.0, 1.5]
    @test summarize(gx; s = :x => mymix).s isa Vector{Float64}
    @test same_table(summarize(gx; s = :x => mysum2),
                     summarize(gx; s = :x => (x -> sum(x))))
    @test same_table(summarize(gx; s = :x => mymisssum6),
                     summarize(gx; s = :x => (x -> sum(x) > 6 ? missing : sum(x))))
    @test same_table(summarize(gx; s = :x => mymissall),
                     summarize(gx; s = :x => (x -> missing)))
    @test same_table(summarize(gx; s = :x => mynomiss),
                     summarize(gx; s = :x => (x -> sum(x))))
    # a result that is, or aliases, the input column is copied
    tc = Table(; g = [1, 2], x = [5, 6])
    r = summarize(group_by(tc, :g); s = :x => myself)
    @test r.s == [5, 6] && r.s !== tc.x
    r.s[1] = 9
    @test tc.x == [5, 6]
    r = summarize(Table(; x = [5]); s = :x => myself)
    @test r.s == [5] && r.s !== getfield(Table(; x = [5]), :columns)[1]
    # a method gets the table's column and the group index
    summarize(gx; s = :x => myprobe)
    col, gi = PROBE[]
    @test col === gf(tg, :columns)[2] && gi === gf(gx, :index)
    summarize(tg; s = :x => myprobe)
    col, gi = PROBE[]
    @test col === gf(tg, :columns)[2] && gi.ngroups == 1
    @test all(==(1), gi.codes) && gi.starts == [1, 6] && gi.perm == 1:5
    @test TableOps._wholeindex(0) isa TableOps.GroupIndex
    @test gf(TableOps._wholeindex(3), :starts) == [1, 4]
    @test gf(TableOps._wholeindex(0), :starts) == [1, 1]
    @test gf(TableOps._wholeindex(0), :ngroups) == 1
    @test gf(TableOps._wholeindex(3), :perm) == [1, 2, 3]
    @test gf(TableOps._wholeindex(3), :codes) == [1, 1, 1]
    @test @inferred(TableOps._wholeindex(3)) isa TableOps.GroupIndex
    @test TableOps._narrowmissing(um(Int)[1, 2]) isa Vector{Int}
    @test TableOps._narrowmissing(um(Int)[1, missing]) isa Vector{Union{Missing,Int}}
    @test TableOps._narrowmissing([1, 2]) isa Vector{Int}
    @test TableOps._narrowmissing(Int[]) isa Vector{Int}
    @test TableOps._narrowmissing(um(Int)[]) isa Vector{Int}
    @test TableOps._narrowmissing([missing]) isa Vector{Missing}
    @test TableOps._narrowmissing(um(Int)[missing, missing]) isa Vector{Missing}
    @test isequal(TableOps._narrowmissing(um(Int)[1, missing]), um(Int)[1, missing])
    @test TableOps._narrowmissing(Any[1, 2]) isa Vector{Any}
    @test TableOps._narrowmissing(Missing[]) isa Vector{Missing}
    @test TableOps._narrowmissing(um(Float64)[NaN, 1.0]) isa Vector{Float64}
    @test TableOps._narrowmissing(um(String)["a"]) == ["a"]
    @test @inferred(TableOps._narrowmissing([1, 2])) isa Vector{Int}
end

@testset "summarize inner functions" begin
    @test TableOps._single(:v, 1, nothing) === 1
    @test TableOps._single(:v, missing, nothing) === missing
    @test TableOps._single(:v, "a", (gx, 1)) == "a"
    @test msg(() -> TableOps._single(:v, (1, 2), nothing)) ==
        "summarize: a result must be a single value per group. Got v gave a value of " *
        "type Tuple{Int64, Int64}." * S1END
    @test @inferred(TableOps._single(:v, 1, nothing)) === 1
    @test @inferred(TableOps._single(:v, 1.5, (gx, 1))) === 1.5
    @test msg(() -> TableOps._single(:v, [1], (gx, 2))) ==
        "summarize: a result must be a single value per group. Got v gave a vector of 1 " *
        "value in group g = \"b\"." * S1END
    @test msg(() -> TableOps._single(:v, nothing, nothing)) ==
        "summarize: a function returned nothing for v. Got nothing. " *
        "Return a value; use missing for an absent one."
    s = TableOps._specs(:summarize, (), (; m = :x => sum))[1]
    @test msg(() -> TableOps._empty_failure(s)) ==
        "summarize: a function failed on a table with no rows. Got m on x. " *
        "Reducers such as maximum take an initial value, for example " *
        ":x => (x -> maximum(x; init = 0)); or make sure the table has rows."
    specs = TableOps._specs(:summarize, (), (; s = :x => (x -> sum(x))))
    @test @inferred(TableOps._summarize(tg, specs)) isa Table
    @test @inferred(TableOps._summarize(gx, specs)) isa Table
    st = TableOps._gsorted(tg, gf(gx, :index), [:x], :summarize)
    @test TableOps._sumparts(specs[1], st, gf(gx, :index), gx) == Any[6, 9]
    @test @inferred(TableOps._sumparts(specs[1], st, gf(gx, :index), gx)) isa Vector{Any}
end

function ref_summary(ks, v, f, srt)
    rows = Dict{Any,Vector{Int}}()
    for (i, k) in enumerate(ks)
        push!(get!(rows, k, Int[]), i)
    end
    order = srt ? sort(collect(keys(rows))) : unique(ks)
    first_ = [rows[k][1] for k in order]
    n = [length(rows[k]) for k in order]
    sv = [sum(v[i] for i in rows[k]) for k in order]
    sf = Any[]
    for k in order
        acc = 0.0
        for i in rows[k]
            acc += f[i]
        end
        push!(sf, acc)
    end
    mx = [maximum(v[i] for i in rows[k]) for k in order]
    (order, first_, n, sv, sf, mx)
end

@testset "summarize on random tables" begin
    rng = StableRNG(41)
    for srt in (true, false), rep in 1:3
        m = 200
        dm = Table(; k1 = um(Int)[Base.rand(rng) < 0.1 ? missing : Base.rand(rng, 1:5)
                                  for _ in 1:m],
                     k2 = [Base.rand(rng, ("a", "b", "c")) for _ in 1:m],
                     v = [Base.rand(rng, -5:20) for _ in 1:m],
                     f = um(Float64)[Base.rand(rng, (NaN, missing, 1.0, 2.5, 0.25))
                                     for _ in 1:m],
                     h = [Base.rand(rng, (1.0, 2.5, 0.25)) for _ in 1:m])
        for kk in ((:k1,), (:k2,), (:k1, :k2))
            gt = group_by(dm, kk...; sort = srt)
            ks = [Tuple(getproperty(dm, k)[i] for k in kk) for i in 1:m]
            order, fr, n, sv, sf, mx = ref_summary(ks, dm.v, dm.f, srt)
            sh = ref_summary(ks, dm.v, dm.h, srt)[5]
            r = summarize(gt; n = :v => (v -> length(v)), s = :v => (v -> sum(v)),
                          sf = :f => (f -> sum(f)), mx = :v => (v -> maximum(v)),
                          fi = :v => (v -> v[1]), c = t -> nrow(t),
                          sh = :h => (h -> sum(h)))
            @test r isa Table && nrow(r) == length(order)
            @test names(r) == [kk..., :n, :s, :sf, :mx, :fi, :c, :sh]
            @test r.sh == sh && eltype(r.sh) == Float64
            @test r.n == n && r.s == sv && r.mx == mx && r.c == n
            @test r.fi == dm.v[fr]
            @test isequal(r.sf, sf)
            @test eltype(r.sf) == (all(ismissing, sf) ? Missing :
                                   any(ismissing, sf) ? Union{Missing,Float64} : Float64)
            for (j, k) in enumerate(kk)
                @test isequal(getproperty(r, k), [o[j] for o in order])
                @test eltype(getproperty(r, k)) == eltype(getproperty(dm, k))
            end
            @test same_table(r, gt |> summarize(n = :v => (v -> length(v)),
                s = :v => (v -> sum(v)), sf = :f => (f -> sum(f)),
                mx = :v => (v -> maximum(v)), fi = :v => (v -> v[1]),
                c = t -> nrow(t), sh = :h => (h -> sum(h))))
        end
        r = summarize(dm; s = :v => (v -> sum(v)), n = :v => (v -> length(v)))
        @test r.s == [sum(dm.v)] && r.n == [m]
    end
end

@testset "n_distinct" begin
    @test n_distinct([1, 2, 1]) == 2 && n_distinct(Int[]) == 0 && n_distinct([5]) == 1
    @test n_distinct([1, missing, missing]) == 2 && n_distinct([missing, missing]) == 1
    @test n_distinct([NaN, NaN, 1.0]) == 2 && n_distinct([0.0, -0.0]) == 1
    @test n_distinct([1, 1, 2], ["a", "a", "b"]) == 2
    @test n_distinct([1, 1, 2], ["a", "b", "b"]) == 3
    @test n_distinct(Int[], String[]) == 0
    @test n_distinct(["a", "b", "a"]) == length(unique(["a", "b", "a"]))
    @test n_distinct(view([1, 2, 1, 3], 2:4)) == 3
    @test n_distinct(collect(skipmissing([1, missing, 1, 2]))) == 2
    @test n_distinct([1 + 2im, 1 + 2im]) == 1
    nn = reinterpret(Float64, 0xfff8000000000000)
    pn = reinterpret(Float64, 0x7ff8000000000001)
    @test n_distinct([NaN, nn, pn]) == 1 && n_distinct([NaN, nn, pn, 1.0]) == 2
    @test n_distinct(um(Float64)[NaN, nn, missing, pn]) == 2
    @test n_distinct(Float32[NaN, reinterpret(Float32, 0xffc00000)]) == 1
    @test n_distinct([NaN, 1.0], [nn, 1.0]) == 2
    @test n_distinct(Any[1, 1.0, "a"]) == 2
    @test n_distinct([1, missing], [missing, 1]) == 2
    @test n_distinct(n_distinct([1, 2]):n_distinct([1, 2, 3])) == 2
    t = Table(; k = um(Int)[1, missing, 1, missing, 2])
    @test n_distinct(t.k) == nrow(distinct(t, :k)) == 3
    @test @inferred(n_distinct([1, 2, 1])) === 2
    @test msg(() -> n_distinct()) ==
        "n_distinct: needs at least one column. Got no arguments. " *
        "Write n_distinct(x) or n_distinct(x, y)."
    @test msg(() -> n_distinct(1)) ==
        "n_distinct: arguments must be vectors. Got 1. Pass columns; to skip missing " *
        "values write n_distinct(collect(skipmissing(x)))."
    @test msg(() -> n_distinct([1, 2, 3], [1, 2])) ==
        "n_distinct: columns have different lengths. Got 3 and 2 rows. " *
        "Pass vectors of the same length."
    @test msg(() -> n_distinct([1], 2)) == msg(() -> n_distinct(2))
    @test msg(() -> n_distinct("ab")) ==
        "n_distinct: arguments must be vectors. Got \"ab\". Pass columns; to skip " *
        "missing values write n_distinct(collect(skipmissing(x)))."
end

# the generic path: f on each group's values, in row order
function generic(f, col, gi)
    [f(col[gi.perm[gi.starts[g]:gi.starts[g + 1] - 1]]) for g in 1:gi.ngroups]
end

function check_reduce(f, col, gi)
    fast = grouped_reduce(f, col, gi)
    @test fast !== nothing && length(fast) == gi.ngroups
    fast === nothing && return fast
    for (a, b) in zip(fast, generic(f, col, gi))
        @test typeof(a) === typeof(b)
        @test isequal(a, b)
    end
    fast
end

mym(x) = sum(x)
TableOps.grouped_reduce(::typeof(mym), col, gi) = [10 * g for g in 1:gi.ngroups]

@testset "grouped_reduce fast paths: hand cases" begin
    gi = TableOps.GroupIndex([2, 1, 2, 1, 2], 2)
    x = [1, 2, 3, 4, 5]
    @test grouped_reduce(sum, x, gi) == [6, 9] && grouped_reduce(sum, x, gi) isa Vector{Int}
    @test grouped_reduce(length, x, gi) == [2, 3]
    @test grouped_reduce(length, x, gi) isa Vector{Int}
    @test grouped_reduce(minimum, x, gi) == [2, 1]
    @test grouped_reduce(maximum, x, gi) == [4, 5]
    @test grouped_reduce(first, x, gi) == [2, 1] && grouped_reduce(last, x, gi) == [4, 5]
    @test grouped_reduce(n_distinct, [1, 1, 2, 1, 2], gi) == [1, 2]
    @test grouped_reduce(n_distinct, [1, 1, 2, 1, 2], gi) isa Vector{Int}
    @test grouped_reduce(n_distinct, ["a", "a", "b", "a", "b"], gi) == [1, 2]
    @test grouped_reduce(first, ["a", "b", "c", "d", "e"], gi) == ["b", "a"]
    @test grouped_reduce(first, ["a", "b", "c", "d", "e"], gi) isa Vector{String}
    @test grouped_reduce(length, um(Int)[1, missing, 3, 4, missing], gi) == [2, 3]
    s8 = grouped_reduce(sum, Int8[100, 100, 100, 1, 1], gi)
    @test s8 == [101, 201] && eltype(s8) == typeof(sum(Int8[]))
    @test grouped_reduce(sum, [true, true, false, true, true], gi) == [2, 2]
    @test grouped_reduce(sum, [true, true, false, true, true], gi) isa Vector{Int}
    @test grouped_reduce(sum, UInt8[200, 200, 200, 100, 100], gi) == UInt[300, 500]
    @test grouped_reduce(sum, UInt8[200, 200, 200, 100, 100], gi) isa Vector{UInt}
    w = grouped_reduce(sum, [typemax(Int), 1, 1, 1, 1], gi)
    @test w[2] == sum([typemax(Int), 1, 1]) && w[2] == typemin(Int) + 1
    @test isequal(grouped_reduce(sum, um(Int)[1, missing, 3, 4, 5], gi), [missing, 9])
    @test grouped_reduce(sum, um(Int)[1, missing, 3, 4, 5], gi) isa
          Vector{Union{Missing,Int}}
    @test grouped_reduce(sum, um(Int)[1, 2, 3, 4, 5], gi) isa Vector{Union{Missing,Int}}
    @test isequal(grouped_reduce(maximum, um(Float64)[1, NaN, 3, 4, missing], gi),
                  [NaN, missing])
    mn = grouped_reduce(minimum, [0.0, -0.0, 0.0, 0.0, 0.0], gi)
    @test isequal(mn, [-0.0, 0.0]) && signbit(mn[1]) && !signbit(mn[2])
    mx = grouped_reduce(maximum, [0.0, -0.0, 0.0, 0.0, 0.0], gi)
    @test isequal(mx, [0.0, 0.0])
    @test grouped_reduce(maximum, [true, false, false, false, true], gi) == [false, true]
    @test grouped_reduce(maximum, UInt8[1, 200, 3, 4, 5], gi) isa Vector{UInt8}
    # no fast path: the generic path computes the value
    @test grouped_reduce(sum, [1.0, 2.0, 3.0, 4.0, 5.0], gi) === nothing
    @test grouped_reduce(sum, Float32[1, 2, 3, 4, 5], gi) === nothing
    @test grouped_reduce(sum, um(Float64)[1, 2, 3, 4, 5], gi) === nothing
    @test grouped_reduce(maximum, ["a", "b", "c", "d", "e"], gi) === nothing
    @test grouped_reduce(sum, Any[1, 2, 3, 4, 5], gi) === nothing
    @test grouped_reduce(first, Any[1, 2, 3, 4, 5], gi) === nothing
    @test grouped_reduce(last, Any[1, 2, 3, 4, 5], gi) === nothing
    @test grouped_reduce(sum, [1 + 2im, 3 + 4im, 1 + 0im, 1 + 0im, 1 + 0im], gi) === nothing
    @test grouped_reduce(sum, [missing, missing, missing, missing, missing], gi) === nothing
    @test grouped_reduce(minimum, [missing, missing, missing, missing, missing], gi) ===
          nothing
    # a column that may hold missing keeps its fast path
    @test grouped_reduce(first, um(Int)[1, missing, 3, 4, 5], gi) isa
          Vector{Union{Missing,Int}}
    @test isequal(grouped_reduce(first, um(Int)[1, missing, 3, 4, 5], gi), [missing, 1])
    @test isequal(grouped_reduce(last, um(Int)[1, missing, 3, 4, 5], gi), [4, 5])
    @test grouped_reduce(first, Union{Missing,Int,String}[1, 2, 3, 4, 5], gi) === nothing
    @test grouped_reduce(first, Union{Int,String}[1, 2, 3, 4, 5], gi) === nothing
    # no groups: typed and empty; no rows: sum is 0
    g0 = TableOps.GroupIndex(Int[], 0)
    @test grouped_reduce(sum, Int[], g0) isa Vector{Int}
    @test isempty(grouped_reduce(sum, Int[], g0))
    @test grouped_reduce(sum, um(Int)[], g0) isa Vector{Union{Missing,Int}}
    @test grouped_reduce(sum, Float64[], g0) === nothing
    @test grouped_reduce(length, Int[], g0) isa Vector{Int}
    @test grouped_reduce(maximum, Int[], g0) isa Vector{Int}
    @test grouped_reduce(first, String[], g0) isa Vector{String}
    @test grouped_reduce(n_distinct, String[], g0) isa Vector{Int}
    w0 = TableOps._wholeindex(0)
    @test grouped_reduce(sum, Int[], w0) == [0] && grouped_reduce(length, Int[], w0) == [0]
    @test grouped_reduce(sum, um(Int)[], w0) == [0]
    @test grouped_reduce(n_distinct, Int[], w0) == [0]
    @test grouped_reduce(maximum, Int[], w0) === nothing
    @test grouped_reduce(minimum, Int[], w0) === nothing
    @test grouped_reduce(first, Int[], w0) === nothing
    @test grouped_reduce(last, Int[], w0) === nothing
    # the result type is typeof(sum(T[]))
    for T in (Bool, Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64)
        col = T === Bool ? [true, false] : T[1, 2]
        r = grouped_reduce(sum, col, TableOps.GroupIndex([1, 1], 1))
        @test eltype(r) == typeof(sum(T[])) && r == [sum(col)]
        @test typeof(r[1]) === typeof(sum(col))
    end
    # an untyped user method is used and not ambiguous
    @test grouped_reduce(mym, ["a"], gi) == [10, 20]
    @test summarize(gx; s = :x => mym).s == [10, 20]
    @test summarize(gx; s = :x => (x -> mym(x))).s == [6, 9]
    @test grouped_reduce(x -> x, [1], gi) === nothing
    # inner functions are type stable
    @test @inferred(TableOps._gsum([1, 2, 3, 4, 5], gi, Int)) isa Vector{Int}
    @test @inferred(TableOps._gsum(um(Int)[1, 2, 3, 4, 5], gi, Int)) isa
          Vector{Union{Missing,Int}}
    @test @inferred(TableOps._gfold(max, [1.0, 2.0, 3.0, 4.0, 5.0], gi)) isa Vector{Float64}
    @test @inferred(TableOps._gfold(min, um(Float64)[1, 2, 3, 4, 5], gi)) isa
          Vector{Union{Missing,Float64}}
    @test @inferred(TableOps._gdistinct([1, 1, 2, 1, 2], 2, gi)) isa Vector{Int}
    @test @inferred(grouped_reduce(sum, x, gi)) isa Vector{Int}
    @test @inferred(grouped_reduce(sum, Int8[1, 2, 3, 4, 5], gi)) isa Vector{Int}
    @test @inferred(grouped_reduce(length, x, gi)) isa Vector{Int}
    @test @inferred(grouped_reduce(n_distinct, x, gi)) isa Vector{Int}
end

@testset "grouped_reduce fast paths: summarize" begin
    r = summarize(gx; s = :x => sum, l = :x => length, a = :x => minimum,
                  b = :x => maximum, f = :x => first, e = :x => last,
                  n = :x => n_distinct)
    @test r.s == [6, 9] && r.l == [2, 3] && r.a == [2, 1] && r.b == [4, 5]
    @test r.f == [2, 1] && r.e == [4, 5] && r.n == [2, 3]
    @test same_table(r, summarize(gx; s = :x => (x -> sum(x)), l = :x => (x -> length(x)),
        a = :x => (x -> minimum(x)), b = :x => (x -> maximum(x)),
        f = :x => (x -> first(x)), e = :x => (x -> last(x)),
        n = :x => (x -> n_distinct(x))))
    gmx = group_by(Table(; g = [1, 1, 2], x = um(Int)[1, 2, 3]), :g)
    @test eltype(summarize(gmx; s = :x => sum).s) == Int
    @test eltype(summarize(gmx; s = :x => (x -> sum(x))).s) == Int
    @test summarize(gmx; s = :x => first).s isa Vector{Int}
    gmm = group_by(Table(; g = [1, 1, 2], x = um(Int)[1, missing, 3]), :g)
    r = summarize(gmm; s = :x => sum)
    @test isequal(r.s, [missing, 3]) && eltype(r.s) == Union{Missing,Int}
    @test same_table(r, summarize(gmm; s = :x => (x -> sum(x))))
    @test same_table(summarize(gmm; s = :x => maximum),
                     summarize(gmm; s = :x => (x -> maximum(x))))
    @test summarize(group_by(Table(; a = Int[], x = um(Int)[]), :a); s = :x => sum).s isa
          Vector{Int}
    z0 = group_by(Table(; a = Int[], x = Int[]), :a)
    @test summarize(z0; s = :x => sum).s isa Vector{Int}
    @test summarize(z0; s = :x => maximum).s isa Vector{Int}
    @test summarize(z0; s = :x => (x -> sum(x))).s isa Vector{Missing}
    # the table with no rows is one group of no rows
    e0 = Table(; x = Int[])
    r = summarize(e0; s = :x => sum, n = :x => length, d = :x => n_distinct)
    @test r.s == [0] && r.n == [0] && r.d == [0] && r.s isa Vector{Int}
    @test same_table(r, summarize(e0; s = :x => (x -> sum(x)), n = :x => (x -> length(x)),
                                  d = :x => (x -> n_distinct(x))))
    @test summarize(Table(; x = um(Int)[]); s = :x => sum).s == [0]
    S4 = "summarize: a function failed on a table with no rows. Got m on x. Reducers " *
        "such as maximum take an initial value, for example " *
        ":x => (x -> maximum(x; init = 0)); or make sure the table has rows."
    for f in (maximum, minimum, first, last)
        @test msg(() -> summarize(e0; m = :x => f)) == S4
    end
    @test summarize(e0; s = :x => mynone).s == [0]
    # a column in a vector is the same spec
    @test summarize(gx; s = [:x] => sum).s == [6, 9]
    # missing is one value of n_distinct
    gn = group_by(Table(; g = [1, 1, 1, 2], x = um(Int)[missing, 1, missing, 2]), :g)
    @test summarize(gn; n = :x => n_distinct).n == [2, 1]
    # the sum of no values has the type the generic path gives
    for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64, Bool),
        U in (T, Union{Missing,T})
        t0 = Table(; x = U[])
        @test same_table(summarize(t0; s = :x => sum),
                         summarize(t0; s = :x => (x -> sum(x))))
        @test summarize(t0; s = :x => sum).s == [0]
    end
    @test grouped_reduce(sum, Int8[], TableOps._wholeindex(0)) == [0]
    @test grouped_reduce(sum, um(Int8)[], TableOps._wholeindex(0)) === nothing
    @test grouped_reduce(sum, um(Int8)[], TableOps.GroupIndex(Int[], 0)) isa
          Vector{Union{Missing,Int}}
    # a union of integer types has no fast path
    gu = TableOps.GroupIndex([2, 1, 2, 1, 2], 2)
    ui = Union{Int8,UInt8}[Int8(1), UInt8(2), Int8(3), UInt8(4), Int8(5)]
    umi = Union{Missing,Int8,UInt8}[Int8(1), UInt8(2), missing, UInt8(4), Int8(5)]
    for f in (sum, minimum, maximum)
        @test grouped_reduce(f, ui, gu) === nothing
        @test grouped_reduce(f, umi, gu) === nothing
    end
    gmix = group_by(Table(; g = [1, 2, 1], x = ui[1:3]), :g)
    for (f, T) in ((sum, Int128), (minimum, Int16), (maximum, Int16))
        @test same_table(summarize(gmix; s = :x => f),
                         summarize(gmix; s = :x => (x -> f(x))))
        @test summarize(gmix; s = :x => f).s isa Vector{T}
    end
    # Bool columns
    gb = group_by(Table(; g = [1, 1, 2], b = [true, false, true]), :g)
    r = summarize(gb; s = :b => sum, a = :b => maximum, f = :b => first)
    @test r.s == [1, 1] && r.a == [true, true] && r.f == [true, true]
    @test r.s isa Vector{Int} && r.a isa Vector{Bool} && r.f isa Vector{Bool}
    @test same_table(summarize(gb; s = :b => sum),
                     summarize(gb; s = :b => (x -> sum(x))))
    # values that are not single: the generic path's error
    gv = group_by(Table(; g = [1, 2], x = [[1], [2]]), :g)
    for f in (first, last)
        @test msg(() -> summarize(gv; s = :x => f)) ==
            msg(() -> summarize(gv; s = :x => (x -> f(x))))
    end
    @test msg(() -> summarize(gv; s = :x => first)) ==
        "summarize: a result must be a single value per group. Got s gave a vector of 1 " *
        "value in group g = 1." * S1END
    gt2 = group_by(Table(; g = [1, 2], x = [(1, 2), (3, 4)]), :g)
    @test msg(() -> summarize(gt2; s = :x => first)) ==
        "summarize: a result must be a single value per group. Got s gave a value of " *
        "type Tuple{Int64, Int64} in group g = 1." * S1END
    @test msg(() -> summarize(gt2; s = :x => first)) ==
        msg(() -> summarize(gt2; s = :x => (x -> first(x))))
    gn0 = group_by(Table(; g = [1, 2], x = Vector{Nothing}([nothing, nothing])), :g)
    @test msg(() -> summarize(gn0; s = :x => first)) ==
        "summarize: a function returned nothing for s. Got nothing. " *
        "Return a value; use missing for an absent one."
    @test msg(() -> summarize(gn0; s = :x => first)) ==
        msg(() -> summarize(gn0; s = :x => (x -> first(x))))
    # the group named is the first with a value
    gvm = group_by(Table(; g = [1, 2], x = Union{Missing,Vector{Int}}[missing, [2]]), :g)
    @test msg(() -> summarize(gvm; s = :x => first)) ==
        "summarize: a result must be a single value per group. Got s gave a vector of 1 " *
        "value in group g = 2." * S1END
    @test msg(() -> summarize(gvm; s = :x => first)) ==
        msg(() -> summarize(gvm; s = :x => (x -> first(x))))
    # ungrouped: the same rule, no group in the message
    @test msg(() -> summarize(Table(; x = [[1]]); s = :x => first)) ==
        "summarize: a result must be a single value per group. Got s gave a vector of 1 " *
        "value." * S1END
end

@testset "grouped_reduce fast paths: random tables against the generic path" begin
    rng = StableRNG(17)
    n = 1000
    codes = [Base.rand(rng, 1:25) for _ in 1:n]
    gi = TableOps.GroupIndex(codes, 25)
    cols = Dict(
        :int => [Base.rand(rng, -9:9) for _ in 1:n],
        :big => [Base.rand(rng, (typemax(Int) - 3, typemin(Int) + 2, 7)) for _ in 1:n],
        :i8 => Int8[Base.rand(rng, -128:127) for _ in 1:n],
        :u8 => UInt8[Base.rand(rng, 0:255) for _ in 1:n],
        :u64 => UInt64[Base.rand(rng, (typemax(UInt64), UInt64(3))) for _ in 1:n],
        :bool => [Base.rand(rng) < 0.5 for _ in 1:n],
        :mint => um(Int)[Base.rand(rng) < 0.05 ? missing : Base.rand(rng, 1:9)
                         for _ in 1:n],
        :mi8 => um(Int8)[Base.rand(rng) < 0.003 ? missing : Base.rand(rng, -100:100)
                         for _ in 1:n],
        :mu8 => um(UInt8)[Base.rand(rng) < 0.003 ? missing : Base.rand(rng, 0:255)
                          for _ in 1:n],
        :mbool => um(Bool)[Base.rand(rng) < 0.003 ? missing : Base.rand(rng) < 0.5
                           for _ in 1:n],
        :f => [Base.rand(rng) for _ in 1:n],
        :f32 => Float32[Base.rand(rng) for _ in 1:n],
        :mf => um(Float64)[Base.rand(rng) < 0.02 ? missing : Base.rand(rng)
                           for _ in 1:n],
        :pool => um(Float64)[[-0.0, 0.0, 1.0, NaN, Inf, -Inf, missing][Base.rand(rng, 1:7)]
                             for _ in 1:n],
        :s => [string(Base.rand(rng, 1:30)) for _ in 1:n])
    for (k, c) in cols, f in (length, first, last, n_distinct)
        check_reduce(f, c, gi)
    end
    for k in (:int, :big, :i8, :u8, :u64, :bool, :mint, :mi8, :mu8, :mbool, :f, :f32,
              :mf, :pool)
        check_reduce(minimum, cols[k], gi)
        check_reduce(maximum, cols[k], gi)
    end
    for k in (:int, :big, :i8, :u8, :u64, :bool, :mint, :mi8, :mu8, :mbool)
        check_reduce(sum, cols[k], gi)
    end
    for k in (:f, :f32, :mf, :pool)
        @test grouped_reduce(sum, cols[k], gi) === nothing
    end
    # the same as the lambda spelling
    d = Table(; g = codes, a = cols[:int], b = cols[:mf], c = cols[:s], f = cols[:f],
                p = cols[:pool], h = cols[:f32], m = cols[:mint])
    gd = group_by(d, :g)
    fast = summarize(gd; s = :a => sum, mx = :b => maximum, n = :c => n_distinct,
                     fi = :c => first, fs = :f => sum, pm = :p => minimum,
                     ps = :p => sum, hs = :h => sum, ms = :m => sum, ml = :m => last,
                     fl = :f => length)
    slow = summarize(gd; s = :a => (x -> sum(x)), mx = :b => (x -> maximum(x)),
                     n = :c => (x -> n_distinct(x)), fi = :c => (x -> first(x)),
                     fs = :f => (x -> sum(x)), pm = :p => (x -> minimum(x)),
                     ps = :p => (x -> sum(x)), hs = :h => (x -> sum(x)),
                     ms = :m => (x -> sum(x)), ml = :m => (x -> last(x)),
                     fl = :f => (x -> length(x)))
    @test same_table(fast, slow)
    @test fast.fs == [sum(view(d.f[codes .== k], :)) for k in fast.g]
    # a loop and a Dict as reference
    ref = Dict{Int,Int}()
    for i in 1:n
        ref[codes[i]] = get(ref, codes[i], 0) + cols[:int][i]
    end
    @test fast.s == [ref[k] for k in fast.g]
    cnt = Dict{Int,Int}()
    for k in codes
        cnt[k] = get(cnt, k, 0) + 1
    end
    @test fast.fl == [cnt[k] for k in fast.g]
    seen = Dict{Int,Set{String}}()
    for i in 1:n
        push!(get!(seen, codes[i], Set{String}()), cols[:s][i])
    end
    @test fast.n == [length(seen[k]) for k in fast.g]
    # the whole table is one group
    @test same_table(summarize(d; s = :a => sum, mx = :b => maximum, n = :c => n_distinct),
                     summarize(d; s = :a => (x -> sum(x)), mx = :b => (x -> maximum(x)),
                               n = :c => (x -> n_distinct(x))))
end

# NaN with another sign or payload, in a large group
function nanmix(::Type{T}, codes, rng, miss) where {T}
    x = Union{Missing,T}[Base.rand(rng, T) for _ in codes]
    bits = T === Float64 ? (0xfff8000000000000, 0x7ff8000000000001) :
           (0xffc00000, 0x7fc00001)
    neg, pay = reinterpret(T, bits[1]), reinterpret(T, bits[2])
    g1, g2 = findall(==(1), codes), findall(==(2), codes)
    x[g1[1]], x[g1[2]], x[g1[3]] = T(NaN), neg, pay
    miss && (x[g1[4]] = missing)
    x[g2[1]], x[g2[2]] = pay, neg
    x[findlast(==(3), codes)] = neg
    miss ? x : T[v for v in x]
end

@testset "grouped_reduce fast paths: large groups" begin
    rng = StableRNG(23)
    n = 12000
    codes = [Base.rand(rng, 1:3) for _ in 1:n]
    gi = TableOps.GroupIndex(codes, 3)
    @test all(g -> 2000 < gi.starts[g + 1] - gi.starts[g] < 5000, 1:3)
    g1 = findall(==(1), codes)
    mi8 = um(Int8)[Base.rand(rng, -100:100) for _ in 1:n]
    mi8[g1[1]] = missing
    cols = Dict(
        :f => [Base.rand(rng) for _ in 1:n],
        :f32 => Float32[Base.rand(rng) for _ in 1:n],
        :pool => um(Float64)[[-0.0, 0.0, 1.0, NaN, Inf, -Inf, missing][Base.rand(rng, 1:7)]
                             for _ in 1:n],
        :nanm => nanmix(Float64, codes, rng, true),
        :nan => nanmix(Float64, codes, rng, false),
        :nanm32 => nanmix(Float32, codes, rng, true),
        :nan32 => nanmix(Float32, codes, rng, false))
    for (k, c) in cols, f in (minimum, maximum)
        check_reduce(f, c, gi)
    end
    check_reduce(sum, mi8, gi)
    check_reduce(sum, UInt64[Base.rand(rng, (typemax(UInt64), UInt64(3))) for _ in 1:n], gi)
    @test isequal(grouped_reduce(sum, mi8, gi)[1], missing)
    @test isequal(grouped_reduce(maximum, cols[:nanm], gi)[1], missing)
    @test isequal(grouped_reduce(maximum, cols[:nan], gi)[1], NaN)
    @test isequal(grouped_reduce(minimum, cols[:nan], gi)[2], NaN)
    @test isequal(grouped_reduce(maximum, cols[:nan], gi)[3], NaN)
end

@testset "grouped_reduce fast paths: one-element groups" begin
    gi = TableOps.GroupIndex([1, 2, 2], 2)
    for col in (Int8[1, 2, 3], um(Int8)[missing, 2, 3], um(Int8)[1, missing, 3],
                um(Int8)[1, 2, missing], UInt8[250, 1, 2], [true, false, true],
                um(Bool)[missing, true, false], um(Bool)[true, missing, false])
        for f in (sum, minimum, first)
            check_reduce(f, col, gi)
        end
    end
    @test isequal(grouped_reduce(sum, um(Int8)[missing, 2, 3], gi), [missing, 5])
    @test isequal(grouped_reduce(minimum, um(Int8)[missing, 2, 3], gi), [missing, 2])
end

@testset "one input column: the typed loop" begin
    # f runs once per group, also when the type changes
    calls = Int[]
    r = summarize(gx; s = :x => (x -> (push!(calls, length(x)); sum(x) / length(x))))
    @test calls == [2, 3] && r.s == [3.0, 3.0] && r.s isa Vector{Float64}
    empty!(calls)
    r = summarize(gx; s = :x => (x -> (push!(calls, length(x)); sum(x) > 6 ? 1 : missing)))
    @test calls == [2, 3] && isequal(r.s, [missing, 1])
    @test r.s isa Vector{Union{Missing,Int}}
    empty!(calls)
    r = summarize(gx; s = :x => (x -> (push!(calls, length(x));
                                       length(x) == 2 ? missing : 1.5)))
    @test calls == [2, 3] && isequal(r.s, [missing, 1.5])
    # a later group gives something that is not a single value
    @test msg(() -> summarize(gx; s = :x => (x -> sum(x) > 6 ? [1] : 1))) ==
        "summarize: a result must be a single value per group. Got s gave a vector of 1 " *
        "value in group g = \"b\"." * S1END
    @test msg(() -> summarize(gx; s = :x => (x -> sum(x) > 6 ? nothing : 1))) ==
        "summarize: a function returned nothing for s. Got nothing. " *
        "Return a value; use missing for an absent one."
    @test msg(() -> summarize(gx; s = :x => (x -> sum(x) > 6 ? (1, 2) : 1))) ==
        "summarize: a result must be a single value per group. Got s gave a value of " *
        "type Tuple{Int64, Int64} in group g = \"b\"." * S1END
    zc = summarize(gx; s = :x => (x -> sum(x) > 6 ? 1.5 : 1)).s
    @test zc == [1.0, 1.5] && zc isa Vector{Float64}
    # the type changes in the middle
    g3 = group_by(Table(; g = [1, 2, 2, 3], x = [1, 2, 3, 4]), :g)
    r = summarize(g3; s = :x => (x -> length(x) == 2 ? missing : sum(x)))
    @test isequal(r.s, [1, missing, 4]) && r.s isa Vector{Union{Missing,Int}}
    @test msg(() -> summarize(g3; s = :x => (x -> length(x) == 1 ? 1 : "a"))) ==
        "summarize: a column mixes element types. Got s holds Int64 in group g = 1 and " *
        "String in group g = 2. " *
        "Give the column one element type, for example by converting the values."
    # the function's errors pass through unchanged, in any group
    @test_throws ErrorException summarize(g3; s = :x => (x -> length(x) == 2 ?
                                                              error("boom") : 1))
    # bit-identical to sum on the group's values
    rng = StableRNG(5)
    n = 500
    codes = [Base.rand(rng, 1:40) for _ in 1:n]
    d = Table(; g = codes, x = [Base.rand(rng) * 10.0^Base.rand(rng, -8:8) for _ in 1:n])
    gd = group_by(d, :g)
    r = summarize(gd; s = :x => sum, a = :x => (x -> sum(x)))
    @test r.s == r.a && r.s isa Vector{Float64}
    for (j, k) in enumerate(r.g)
        v = [d.x[i] for i in 1:n if codes[i] == k]
        @test r.s[j] === sum(view(v, 1:length(v)))
    end
    # inner loop is type stable
    col = [1.0, 2.0, 3.0, 4.0, 5.0]
    gi = TableOps.GroupIndex([1, 1, 2, 2, 2], 2)
    out = Vector{Float64}(undef, 2)
    out[1] = sum(view(col, 1:2))
    @test @inferred(TableOps._fill1!(sum, col, gi, out, Ref{Any}(nothing))) == 3
    @test out == [3.0, 12.0]
    bad = Ref{Any}(nothing)
    @test TableOps._fill1!(x -> length(x) == 2 ? 1.0 : "a", col, gi, out, bad) == 2
    @test bad[] == "a"
end

mynonvec(x) = sum(x)
TableOps.grouped_reduce(::typeof(mynonvec), col, gi) = 5
mytuple(x) = sum(x)
TableOps.grouped_reduce(::typeof(mytuple), col, gi) = (1, 2)
mybool(x) = sum(x)
TableOps.grouped_reduce(::typeof(mybool), col, gi) = [g == 1 for g in 1:gi.ngroups]
myboolm(x) = sum(x)
TableOps.grouped_reduce(::typeof(myboolm), col, gi) =
    um(Bool)[g == 1 ? missing : true for g in 1:gi.ngroups]
myboolnm(x) = sum(x)
TableOps.grouped_reduce(::typeof(myboolnm), col, gi) =
    um(Bool)[g == 1 for g in 1:gi.ngroups]
myerr(x) = sum(x)
TableOps.grouped_reduce(::typeof(myerr), col, gi) = error("boom")
myargerr(x) = sum(x)
TableOps.grouped_reduce(::typeof(myargerr), col, gi) = throw(ArgumentError("custom"))
myvecs(x) = sum(x)
TableOps.grouped_reduce(::typeof(myvecs), col, gi) = [[g] for g in 1:gi.ngroups]

@testset "grouped_reduce methods: results of a user method" begin
    @test msg(() -> summarize(gx; s = :x => mynonvec)) ==
        "summarize: grouped_reduce returned something that is not a vector. " *
        "Got s gave a value of type Int64. Return a vector with one value per group, " *
        "or return nothing for no fast path."
    @test msg(() -> summarize(tg; s = :x => mytuple)) ==
        "summarize: grouped_reduce returned something that is not a vector. " *
        "Got s gave a value of type Tuple{Int64, Int64}. Return a vector with one value " *
        "per group, or return nothing for no fast path."
    r = summarize(gx; s = :x => mybool)
    @test r.s == [true, false] && r.s isa Vector{Bool}
    r = summarize(gx; s = :x => myboolm)
    @test isequal(r.s, [missing, true]) && r.s isa Vector{Union{Missing,Bool}}
    r = summarize(gx; s = :x => myboolnm)
    @test r.s == [true, false] && r.s isa Vector{Bool}
    @test same_table(summarize(gx; s = :x => mybool),
                     summarize(gx; s = :x => (x -> sum(x) < 7)))
    @test same_table(summarize(gx; s = :x => myboolm),
                     summarize(gx; s = :x => (x -> sum(x) < 7 ? missing : true)))
    # an error in a method passes through
    @test_throws ErrorException summarize(gx; s = :x => myerr)
    @test_throws ErrorException summarize(Table(; x = Int[]); s = :x => myerr)
    @test msg(() -> summarize(gx; s = :x => myargerr)) == "custom"
    @test msg(() -> summarize(Table(; x = Int[]); s = :x => myargerr)) == "custom"
    # a vector is not a single value, from a method too
    @test msg(() -> summarize(gx; s = :x => myvecs)) ==
        "summarize: a result must be a single value per group. Got s gave a vector of 1 " *
        "value in group g = \"a\"." * S1END
    @test summarize(Table(); n = t -> nrow(t)).n == [0]
end

@testset "tally" begin
    r = tally(tg, :g)
    @test r isa Table && r.g == ["a", "b"] && r.n == [2, 3] && names(r) == [:g, :n]
    @test eltype(r.n) == Int && eltype(r.g) == String
    @test tally(gx).g == ["a", "b"] && tally(gx).n == [2, 3] && tally(gx) isa Table
    r = tally(gx, :x)
    @test r.g == ["a", "a", "b", "b", "b"] && r.x == [2, 4, 1, 3, 5]
    @test r.n == [1, 1, 1, 1, 1] && names(r) == [:g, :x, :n]
    @test same_table(tally(gx, :g), tally(gx)) && same_table(tally(gx, :g, :g), tally(gx))
    @test tally(group_by(tg, :g; sort = false)).g == ["b", "a"]
    @test tally(group_by(tg, :g; sort = false)).n == [3, 2]
    @test tally(tg).n == [5] && names(tally(tg)) == [:n] && tally(tg) isa Table
    @test tally(Table(; x = Int[])).n == [0] && tally(Table()).n == [0]
    @test tally(tg; name = :c).c == [5] && tally(tg; name = "c").c == [5]
    @test tally(tg, :g; name = :count).count == [2, 3]
    @test tally(tg, :g; name = "c").c == [2, 3]
    @test tally(tg, startswith("g")).n == [2, 3] && tally(tg, "g").n == [2, 3]
    @test tally(tg, [:g, :x]).n == [1, 1, 1, 1, 1]
    r = tally(Table(; g = ["a", "b", "a"], n = [1, 2, 3]), :g; name = :count)
    @test r.count == [2, 1] && names(r) == [:g, :count]
    m = Table(; k = um(Int)[2, missing, 1, missing])
    r = tally(m, :k)
    @test isequal(r.k, [1, 2, missing]) && r.n == [1, 1, 2]
    @test eltype(r.k) == Union{Missing,Int}
    @test nrow(tally(m, :k)) == nrow(distinct(m, :k))
    @test tally(Table(; k = [-0.0, 0.0]), :k).n == [2]
    @test tally(Table(; k = [NaN, NaN, 1.0]), :k).n == [1, 2]
    @test nrow(tally(Table(; a = Int[]), :a)) == 0
    @test eltype(tally(Table(; a = Int[]), :a).a) == Int
    @test eltype(tally(Table(; a = Int[]), :a).n) == Int
    @test tally(Table(; a = [1]), :a).n == [1]
    @test tally(Table(; a = [missing, missing]), :a).n == [2]
    @test nrow(tally(group_by(Table(; g = Int[], x = Int[]), :g))) == 0
    u = Table(; var"unit price" = [1.5, 2.5, 1.5], 名前 = ["x", "y", "x"])
    @test tally(u, Symbol("unit price"), "名前").n == [2, 1]
    @test tally(u, "名前").名前 == ["x", "y"]
    @test same_table(tally(tg, :g), summarize(gx; n = :g => length))
    @test same_table(check_forms_agree(tally, tg, :g), tally(tg, :g))
    @test same_table(check_forms_agree(tally, tg, :g; name = :c), tally(tg, :g; name = :c))
    @test same_table(tg |> tally(:g), tally(tg, :g))
    @test same_table(tg |> tally(), tally(tg)) && same_table(tg |> tally(; name = :c),
                                                             tally(tg; name = :c))
    @test same_table(gx |> tally(:x), tally(gx, :x))
    check_input_unchanged(x -> tally(x, :g), tg)
    check_grouped_input_unchanged(g -> tally(g), gx)
    check_grouped_input_unchanged(g -> tally(g, :x), gx)
    check_concrete_eltypes(tally(tg, :g))
    check_concrete_eltypes(tally(tg))
    @test tally((g = [1, 1, 2],), :g).n == [2, 1]
    @test tally((g = [1, 1, 2],)).n == [3]
    @test msg(() -> tally(Table(; n = [1, 1]), :n)) ==
        "tally: the count column has the name of a group column. Got :n. " *
        "Choose another name, for example name = :count."
    @test msg(() -> tally(gx; name = :g)) ==
        "tally: the count column has the name of a group column. Got :g. " *
        "Choose another name, for example name = :count."
    @test msg(() -> tally(gx, :x; name = "x")) ==
        "tally: the count column has the name of a group column. Got :x. " *
        "Choose another name, for example name = :count."
    @test msg(() -> tally(tg, :g; name = 1)) ==
        "tally: name must be a column name. Got 1. Write name = :n or name = \"n\"."
    @test msg(() -> tally(:g; name = 1)) == msg(() -> tally(tg, :g; name = 1))
    @test msg(() -> tally(; name = 1)) == msg(() -> tally(tg, :g; name = 1))
    @test msg(() -> tally(tg; name = 1)) == msg(() -> tally(tg, :g; name = 1))
    @test msg(() -> tally(tg, :zz)) ==
        "tally: column not found. Got :zz. Available columns: :g, :x."
    @test msg(() -> tally(5)) ==
        "tally: the first argument is neither a table nor a column picker. Got 5. " *
        "Pass a table, or pickers such as tally(:a, :b) for the pipe form."
    @test msg(() -> tally(tg, startswith("zz"))) ==
        "tally: no columns picked. Got an empty selection. Name at least one column, " *
        "for example tally(t, :a); to count all rows write tally(t)."
    @test msg(() -> tally(Table(; c = [1 + 2im]), :c)) ==
        "tally: a group key has no order. Got c with element type Complex{Int64}. " *
        "Groups are sorted by key, and isless cannot compare these values; use " *
        "t |> group_by(:c; sort = false) |> tally for the order of first appearance, " *
        "or convert the column first."
    @test msg(() -> tally(group_by(Table(; g = [1], c = [1 + 2im]), :g), :c)) ==
        "tally: a group key has no order. Got c with element type Complex{Int64}. " *
        "Groups are sorted by key, and isless cannot compare these values; use " *
        "t |> group_by(:g, :c; sort = false) |> tally for the order of first " *
        "appearance, or convert the column first."
    @test msg(() -> tally(Table(; a = [1], c = [1 + 2im]), :a, :c)) ==
        "tally: a group key has no order. Got c with element type Complex{Int64}. " *
        "Groups are sorted by key, and isless cannot compare these values; use " *
        "t |> group_by(:a, :c; sort = false) |> tally for the order of first " *
        "appearance, or convert the column first."
    @test msg(() -> tally(Table(; var"a b" = [1], c = [1 + 2im]), :c, "a b")) ==
        "tally: a group key has no order. Got c with element type Complex{Int64}. " *
        "Groups are sorted by key, and isless cannot compare these values; use " *
        "t |> group_by(:c, Symbol(\"a b\"); sort = false) |> tally for the order of " *
        "first appearance, or convert the column first."
    @test msg(() -> tally(gx, startswith("zz"))) == msg(() -> tally(tg, startswith("zz")))
    @test msg(() -> tally(startswith("zz"))(gx)) == msg(() -> tally(tg, startswith("zz")))
    @test msg(() -> tally(tg, startswith("g"); name = :g)) ==
        "tally: the count column has the name of a group column. Got :g. " *
        "Choose another name, for example name = :count."
    @test msg(() -> group_by(Table(; c = [1 + 2im]), :c)) ==
        "group_by: a group key has no order. Got c with element type Complex{Int64}. " *
        "Groups are sorted by key, and isless cannot compare these values; use " *
        "sort = false for the order of first appearance, or convert the column first."
    # regrouped tables; picks sort whatever the grouping
    w = tally(where(gx, :x => each(>(2))))
    @test w.g == ["a", "b"] && w.n == [1, 2] && w isa Table
    w = tally(slice_head(gx; n = 1))
    @test w.g == ["a", "b"] && w.n == [1, 1]
    w = tally(slice_head(gx; n = 1), :x)
    @test w.g == ["a", "b"] && w.x == [2, 1] && w.n == [1, 1]
    sg = group_by(tg, :g; sort = false)
    @test tally(sg).g == ["b", "a"] && tally(sg).n == [3, 2]
    w = tally(sg, :x)
    @test w.g == ["a", "a", "b", "b", "b"] && w.x == [2, 4, 1, 3, 5]
    @test @inferred(TableOps._tally(tg, (:g,), :n)) isa Table
    @test @inferred(TableOps._tally(gx, (:x,), :n)) isa Table
    @test @inferred(TableOps._tally(tg, (), :n)) isa Table
    ct = Table(; c = [1 + 2im, 3im, 1 + 2im])
    @test tally(group_by(ct, :c; sort = false)).n == [2, 1]
    @test tally(group_by(ct, :c; sort = false)).c == [1 + 2im, 3im]
end

@testset "tally on random tables" begin
    rng = StableRNG(77)
    for rep in 1:4
        m = 150
        dm = Table(; k1 = um(Int)[Base.rand(rng) < 0.1 ? missing : Base.rand(rng, 1:5)
                                  for _ in 1:m],
                     k2 = [Base.rand(rng, ("a", "b", "c")) for _ in 1:m],
                     v = [Base.rand(rng, 1:3) for _ in 1:m])
        for kk in ((:k1,), (:k2,), (:k1, :k2))
            cnt = Dict{Any,Int}()
            for i in 1:m
                k = Tuple(getproperty(dm, c)[i] for c in kk)
                cnt[k] = get(cnt, k, 0) + 1
            end
            skey(k) = Tuple(x === missing ? (1, 0) : (0, x) for x in k)
            order = sort!(collect(keys(cnt)); by = skey)
            r = tally(dm, kk...)
            @test names(r) == [kk..., :n] && r.n == [cnt[k] for k in order]
            for (j, c) in enumerate(kk)
                @test isequal(getproperty(r, c), [k[j] for k in order])
                @test eltype(getproperty(r, c)) == eltype(getproperty(dm, c))
            end
            @test sum(r.n) == m
            @test same_table(r, tally(group_by(dm, kk...)))
        end
        r = tally(group_by(dm, :k2), :v)
        cnt = Dict{Tuple{String,Int},Int}()
        for i in 1:m
            k = (dm.k2[i], dm.v[i])
            cnt[k] = get(cnt, k, 0) + 1
        end
        order = sort!(collect(keys(cnt)))
        @test r.k2 == [k[1] for k in order] && r.v == [k[2] for k in order]
        @test r.n == [cnt[k] for k in order]
        @test same_table(r, tally(dm, :k2, :v))
    end
end

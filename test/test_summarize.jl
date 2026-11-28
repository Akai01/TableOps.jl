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
        "values in group g = \"a\"." * S1END
    @test msg(() -> summarize(gx; v = :x => each(x -> x))) ==
        msg(() -> summarize(gx; v = :x => (x -> x)))
    @test msg(() -> summarize(gx; z = :x => (x -> sum(x) > 6 ? 1 : 1.5))) ==
        "summarize: a column mixes element types. Got z holds Float64 in group " *
        "g = \"a\" and Int64 in group g = \"b\". " *
        "Give the column one element type, for example by converting the values."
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
        "summarize: a value must be a single value or a vector. Got (1, 2). " *
        "Pass a vector with one value per row (collect a generator first), or wrap " *
        "the value in a vector: name = [x]."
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
const PROBE = Ref{Any}(nothing)
myprobe(x) = sum(x)
function TableOps.grouped_reduce(::typeof(myprobe), col::AbstractVector{Int},
                                 gi::TableOps.GroupIndex)
    PROBE[] = (col, gi)
    [1 for _ in 1:gi.ngroups]
end
mynone(x) = sum(x)
TableOps.grouped_reduce(::typeof(mynone), col::AbstractVector, gi::TableOps.GroupIndex) =
    nothing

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
    @test msg(() -> summarize(gx; s = :x => mymix)) ==
        "summarize: a column mixes element types. Got s holds Int64 and Float64. " *
        "Give the column one element type, for example by converting the values."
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

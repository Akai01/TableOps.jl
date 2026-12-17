using Test, TableOps, StableRNGs
isdefined(@__MODULE__, :same_table) || include("checks.jl")
isdefined(@__MODULE__, :um) || (um(T) = Union{Missing,T})
jn(t) = getfield(t, :names)
jcol(t, n::Symbol) = getfield(t, :columns)[getfield(t, :lookup)[n]]
# A table with the given element types, written out by hand.
jt(; kw...) = Table(; kw...)

# A vector of another package's kind: a pool and references.
struct JPooled <: AbstractVector{String}
    refs::Vector{Int}
    pool::Vector{String}
end
Base.size(p::JPooled) = size(p.refs)
Base.getindex(p::JPooled, i::Int) = p.pool[p.refs[i]]

@testset "join: by" begin
    P = TableOps._bypairs
    @test P(:inner_join, :k) == [:k => :k]
    @test P(:inner_join, "k") == [:k => :k]
    @test P(:inner_join, [:a, "b"]) == [:a => :a, :b => :b]
    @test P(:inner_join, (:a, :b)) == [:a => :a, :b => :b]
    @test P(:inner_join, :a => :b) == [:a => :b]
    @test P(:inner_join, [:a => :b]) == [:a => :b]
    @test P(:inner_join, ["a" => "b", :c]) == [:a => :b, :c => :c]
    @test P(:inner_join, [Symbol("unit price") => :名前]) == [Symbol("unit price") => :名前]
    @test msg(() -> P(:inner_join, Symbol[])) ==
        "inner_join: by names no key column. Got Symbol[]. Write by = :id, " *
        "by = [:a, :b] or by = [:a => :b]; for every pair of rows use cross_join."
    @test msg(() -> P(:left_join, [1])) ==
        "left_join: by must name key columns. Got 1. Write by = :id, by = [:a, :b] " *
        "or by = [:a => :b] for a key with another name on the right."
    @test msg(() -> P(:left_join, [:a => 1])) ==
        "left_join: by must name key columns. Got :a => 1. Write by = :id, " *
        "by = [:a, :b] or by = [:a => :b] for a key with another name on the right."
    @test msg(() -> P(:left_join, 3)) ==
        "left_join: by must name key columns. Got 3. Write by = :id, by = [:a, :b] " *
        "or by = [:a => :b] for a key with another name on the right."

    x = jt(; k = [1], a = ["p"])
    @test msg(() -> TableOps._nobycols(:left_join, x, jt(; k = [1], a = [2], b = [3]))) ==
        "left_join: by is required. Got by was not given (shared columns: :k, :a). " *
        "Name the key columns, for example by = :k; a join never guesses its key."
    @test msg(() -> TableOps._nobycols(:semi_join, x, jt(; z = [1]))) ==
        "semi_join: by is required. Got by was not given and the tables share no " *
        "column. Name the key columns of both tables, for example " *
        "by = [:id => :customer_id]."
    @test msg(() -> TableOps._joinkeys(:inner_join, x, x, nothing)) ==
        "inner_join: by is required. Got by was not given (shared columns: :k, :a). " *
        "Name the key columns, for example by = :k; a join never guesses its key."

    C = TableOps._checkkeys
    @test (C(:left_join, "left", [:id, :name], [:id]); true)
    @test msg(() -> C(:left_join, "left", [:id, :name], [:ids])) ==
        "left_join: a key column is not in the left table. Got :ids. " *
        "Did you mean :id?"
    @test msg(() -> C(:left_join, "right", [:id, :name], [:zzz])) ==
        "left_join: a key column is not in the right table. Got :zzz. " *
        "Available columns: :id, :name."
    @test msg(() -> C(:left_join, "right", Symbol[], [:zzz])) ==
        "left_join: a key column is not in the right table. Got :zzz. " *
        "The table has no columns."
    @test msg(() -> C(:left_join, "left", [:a, :b], [:a, :a])) ==
        "left_join: a key column is named twice on the left side. Got :a. " *
        "Name each key column once."
end

@testset "join: options" begin
    R = TableOps._relationship
    @test R(:inner_join, nothing) === nothing
    @test R(:inner_join, :one_to_one) === :one_to_one
    @test R(:inner_join, "many_to_one") === :many_to_one
    @test R(:inner_join, :many_to_many) === :many_to_many
    @test msg(() -> R(:inner_join, :many)) ==
        "inner_join: relationship is not one of the allowed values. Got :many. " *
        "Write :one_to_one, :one_to_many, :many_to_one or :many_to_many, or leave it out."
    @test msg(() -> R(:inner_join, 1)) ==
        "inner_join: relationship is not one of the allowed values. Got 1. " *
        "Write :one_to_one, :one_to_many, :many_to_one or :many_to_many, or leave it out."
    S = TableOps._suffix
    @test S(:inner_join, ("_x", "_y")) == ("_x", "_y")
    @test S(:inner_join, ["_a", SubString("_bc", 1, 2)]) == ("_a", "_b")
    @test S(:inner_join, ("", "_y")) == ("", "_y")
    @test msg(() -> S(:inner_join, ("a",))) ==
        "inner_join: suffix must be two strings. Got (\"a\",). " *
        "Write suffix = (\"_x\", \"_y\")."
    @test msg(() -> S(:inner_join, ("a", :b))) ==
        "inner_join: suffix must be two strings. Got (\"a\", :b). " *
        "Write suffix = (\"_x\", \"_y\")."
    @test msg(() -> S(:inner_join, "_x")) ==
        "inner_join: suffix must be two strings. Got \"_x\". " *
        "Write suffix = (\"_x\", \"_y\")."
    O = TableOps._joinopts
    @test O(:left_join, :one_to_one, true, ("_a", "_b")) ==
        (:one_to_one, true, ("_a", "_b"))
    @test msg(() -> O(:left_join, nothing, 1, ("_x", "_y"))) ==
        "left_join: match_missing must be true or false. Got 1. " *
        "Write match_missing = true or match_missing = false."
end

@testset "join: key types" begin
    K = TableOps._keytype
    @test K(:inner_join, :k, :k, [1], [2]) === Int
    @test K(:inner_join, :k, :k, [1], um(Int)[2]) === Int
    @test K(:inner_join, :k, :k, Int8[1], [2]) === Int
    @test K(:inner_join, :k, :k, UInt8[1], Int8[2]) === Int16
    @test K(:inner_join, :k, :k, UInt64[1], [2]) === Int128
    @test K(:inner_join, :k, :k, [1], [2.5]) === Float64
    @test K(:inner_join, :k, :k, Float32[1], [2]) === Float64
    @test K(:inner_join, :k, :k, Float32[1], Float64[2]) === Float64
    @test K(:inner_join, :k, :k, Float16[1], Float32[2]) === Float32
    @test K(:inner_join, :k, :k, ["a"], SubString.(["a"])) === String
    @test K(:inner_join, :k, :k, SubString.(["a"]), SubString.(["a"])) ===
        SubString{String}
    @test K(:inner_join, :k, :k, Missing[missing], [1]) === Int
    @test K(:inner_join, :k, :k, [1.5], Missing[missing]) === Float64
    @test K(:inner_join, :k, :k, Missing[missing], Missing[missing]) === Union{}
    @test K(:inner_join, :k, :k, [:a], [:b]) === Symbol
    @test K(:inner_join, :k, :k, Any[1], Any[2]) === Any
    @test msg(() -> K(:inner_join, :id, :id, [1], ["a"])) ==
        "inner_join: the values do not combine. Got the key column id: Int64 and " *
        "String. " *
        "Numbers combine with numbers and text with text; any other mix is an error. " *
        "Convert the values to one type first."
    @test msg(() -> K(:left_join, :id, :key, [1], ["a"])) ==
        "left_join: the values do not combine. Got the key columns id and key: " *
        "Int64 and String. " *
        "Numbers combine with numbers and text with text; any other mix is an error. " *
        "Convert the values to one type first."
    @test msg(() -> K(:left_join, :k, :k, [true], [1])) ==
        "left_join: the values do not combine. Got the key column k: Bool and Int64. " *
        "Numbers combine with numbers and text with text; any other mix is an error. " *
        "Convert the values to one type first."
    @test msg(() -> K(:left_join, :k, :k, [:a], ["a"])) ==
        "left_join: the values do not combine. Got the key column k: Symbol and " *
        "String. " *
        "Numbers combine with numbers and text with text; any other mix is an error. " *
        "Convert the values to one type first."
    @test msg(() -> K(:left_join, :k, :k, UInt128[1], Int8[1])) ==
        "left_join: the values do not combine. Got the key column k: UInt128 and " *
        "Int8. " *
        "Numbers combine with numbers and text with text; any other mix is an error. " *
        "Convert the values to one type first."

    C = TableOps._keycol
    v = [1, 2]
    @test C(:inner_join, :k, v, Int) === v
    @test C(:inner_join, :k, v, Float64) == [1.0, 2.0]
    @test C(:inner_join, :k, v, Float64) isa Vector{Float64}
    @test C(:inner_join, :k, um(Int)[1, missing], Float64) isa Vector{um(Float64)}
    @test isequal(C(:inner_join, :k, um(Int)[1, missing], Float64), [1.0, missing])
    @test C(:inner_join, :k, SubString.(["a", "b"]), String) isa Vector{String}
    @test C(:inner_join, :k, Missing[missing], Int) isa Vector{um(Int)}
    @test C(:inner_join, :k, [2^53], Float64) == [2.0^53]
    @test msg(() -> C(:inner_join, :id, [1, 2^53 + 1], Float64)) ==
        "inner_join: an integer key has no exact Float64 value. Got id holds " *
        "9007199254740993. Convert the key columns to one type yourself; Float64 " *
        "holds every integer up to 2^53."
    @test msg(() -> C(:inner_join, :id, Int32[16777217], Float32)) ==
        "inner_join: an integer key has no exact Float32 value. Got id holds " *
        "16777217. Convert the key columns to one type yourself; Float32 holds every " *
        "integer up to 2^24."

    J = TableOps._joinkeys
    x = jt(; k = [1, 2], j = ["a", "b"], v = [1.0, 2.0])
    y = jt(; id = [1.0, 2.0], j = ["a", "b"])
    r = J(:inner_join, x, y, [:k => :id, :j])
    @test r.lk == [:k, :j] && r.rk == [:id, :j] && r.T == [Float64, String]
    @test r.lcols[1] == [1.0, 2.0] && r.lcols[1] isa Vector{Float64}
    @test r.lcols[2] === jcol(x, :j) && r.rcols[1] === jcol(y, :id)
    @test msg(() -> J(:inner_join, x, y, [:k => :j])) ==
        "inner_join: the values do not combine. Got the key columns k and j: " *
        "Int64 and String. " *
        "Numbers combine with numbers and text with text; any other mix is an error. " *
        "Convert the values to one type first."
    @test msg(() -> J(:inner_join, x, y, :k)) ==
        "inner_join: a key column is not in the right table. Got :k. " *
        "Available columns: :id, :j."
end

@testset "join: rows, order and columns" begin
    x = jt(; k = [3, 1, 2, 1], a = ["p", "q", "r", "s"])
    y = jt(; k = [1, 4, 1, 3], b = ["u", "v", "w", "z"])
    mm = :many_to_many
    r = inner_join(x, y; by = :k, relationship = mm)
    @test same_table(r, jt(; k = [3, 1, 1, 1, 1], a = ["p", "q", "q", "s", "s"],
                             b = ["z", "u", "w", "u", "w"]))
    r = left_join(x, y; by = :k, relationship = mm)
    @test same_table(r, jt(; k = [3, 1, 1, 2, 1, 1], a = ["p", "q", "q", "r", "s", "s"],
                             b = um(String)["z", "u", "w", missing, "u", "w"]))
    r = right_join(x, y; by = :k, relationship = mm)
    @test same_table(r, jt(; k = [3, 1, 1, 1, 1, 4],
                             a = um(String)["p", "q", "q", "s", "s", missing],
                             b = ["z", "u", "w", "u", "w", "v"]))
    r = full_join(x, y; by = :k, relationship = mm)
    @test same_table(r, jt(; k = [3, 1, 1, 2, 1, 1, 4],
                             a = um(String)["p", "q", "q", "r", "s", "s", missing],
                             b = um(String)["z", "u", "w", missing, "u", "w", "v"]))
    # right order decides the unmatched rows
    xo = jt(; k = [2, 1, 2], a = [1, 2, 3])
    yo = jt(; k = [2, 3, 1, 2], b = [1, 2, 3, 4])
    @test same_table(right_join(xo, yo; by = :k, relationship = mm),
        jt(; k = [2, 2, 1, 2, 2, 3], a = um(Int)[1, 1, 2, 3, 3, missing],
             b = [1, 4, 3, 1, 4, 2]))
    @test same_table(full_join(xo, yo; by = :k, relationship = mm),
        jt(; k = [2, 2, 1, 2, 2, 3], a = um(Int)[1, 1, 2, 3, 3, missing],
             b = um(Int)[1, 4, 3, 1, 4, 2]))

    # no match at all, every row matched
    z = jt(; k = [9], b = ["n"])
    @test same_table(inner_join(x, z; by = :k), jt(; k = Int[], a = String[], b = String[]))
    @test same_table(left_join(x, z; by = :k),
        jt(; k = [3, 1, 2, 1], a = ["p", "q", "r", "s"],
             b = um(String)[missing, missing, missing, missing]))
    @test same_table(full_join(x, z; by = :k),
        jt(; k = [3, 1, 2, 1, 9], a = um(String)["p", "q", "r", "s", missing],
             b = um(String)[missing, missing, missing, missing, "n"]))
    @test same_table(right_join(x, z; by = :k),
        jt(; k = [9], a = um(String)[missing], b = ["n"]))
    dim = jt(; k = [1, 2, 3], b = ["u", "v", "w"])
    r = left_join(x, dim; by = :k)
    @test same_table(r, jt(; k = [3, 1, 2, 1], a = ["p", "q", "r", "s"],
                             b = um(String)["w", "u", "v", "u"]))
    @test eltype(jcol(r, :b)) == um(String)        # the types decide, not the values

    # by forms
    yid = jt(; id = [1, 4, 1, 3], b = ["u", "v", "w", "z"])
    @test same_table(left_join(x, yid; by = :k => :id, relationship = mm),
        left_join(x, y; by = :k, relationship = mm))
    @test same_table(left_join(x, yid; by = [:k => :id], relationship = mm),
        left_join(x, y; by = "k", relationship = mm))
    @test same_table(left_join(x, y; by = [:k], relationship = mm),
        left_join(x, y; by = :k, relationship = mm))
    x2 = jt(; a = [1, 1, 2], b = ["x", "y", "x"], v = [1, 2, 3])
    y2 = jt(; a = [1, 2, 2], b = ["y", "x", "z"], w = [4, 5, 6])
    @test same_table(full_join(x2, y2; by = [:a, :b]),
        jt(; a = [1, 1, 2, 2], b = ["x", "y", "x", "z"], v = um(Int)[1, 2, 3, missing],
             w = um(Int)[missing, 4, 5, 6]))
    @test same_table(inner_join(x2, y2; by = [:a, :b]),
        jt(; a = [1, 2], b = ["y", "x"], v = [2, 3], w = [4, 5]))
    @test same_table(inner_join(x2, y2; by = :a, relationship = mm, suffix = ("_l", "_r")),
        jt(; a = [1, 1, 2, 2], b_l = ["x", "y", "x", "x"], v = [1, 2, 3, 3],
             b_r = ["y", "y", "x", "z"], w = [4, 4, 5, 6]))
    # a right key with another name is dropped
    @test jn(left_join(x, yid; by = :k => :id, relationship = mm)) == [:k, :a, :b]
    @test jn(right_join(x, yid; by = :k => :id, relationship = mm)) == [:k, :a, :b]
    # a left non-key named like the right key is no clash
    xb = jt(; k = [1, 2], id = ["a", "b"])
    @test same_table(left_join(xb, jt(; id = [1], w = [5]); by = :k => :id),
        jt(; k = [1, 2], id = ["a", "b"], w = um(Int)[5, missing]))
    # a key twice is refused before matching
    @test msg(() -> left_join(x, y; by = [:k, :k])) ==
        "left_join: a key column is named twice on the left side. Got :k. " *
        "Name each key column once."
    @test msg(() -> left_join(x, yid; by = [:k => :id, :a => :id])) ==
        "left_join: a key column is named twice on the right side. Got :id. " *
        "Name each key column once."
    @test msg(() -> left_join(x, y)) ==
        "left_join: by is required. Got by was not given (shared columns: :k). " *
        "Name the key columns, for example by = :k; a join never guesses its key."
    @test msg(() -> left_join(x, y; by = :kk)) ==
        "left_join: a key column is not in the left table. Got :kk. " *
        "Available columns: :k, :a."
    @test msg(() -> left_join(x, 3; by = :k)) ==
        "left_join: input is not a Tables.jl table. Got Int64. Pass a NamedTuple of " *
        "vectors, a vector of NamedTuples or another Tables.jl table; collect a " *
        "generator first: Table(collect(x))."
    @test msg(() -> left_join(3, y; by = :k)) ==
        "left_join: input is not a Tables.jl table. Got Int64. Pass a NamedTuple of " *
        "vectors, a vector of NamedTuples or another Tables.jl table; collect a " *
        "generator first: Table(collect(x))."
    @test msg(() -> left_join(3; by = :k)) ==
        "left_join: input is not a Tables.jl table. Got Int64. Pass a NamedTuple of " *
        "vectors, a vector of NamedTuples or another Tables.jl table; collect a " *
        "generator first: Table(collect(x))."
    @test msg(() -> left_join(x, y; by = :k, match_missing = 1)) ==
        "left_join: match_missing must be true or false. Got 1. " *
        "Write match_missing = true or match_missing = false."
    @test msg(() -> left_join(y; by = :k, suffix = "a")) ==
        "left_join: suffix must be two strings. Got \"a\". " *
        "Write suffix = (\"_x\", \"_y\")."
end

@testset "join: key columns of different types" begin
    xi = jt(; k = [1, 2, 3], a = [1, 2, 3])
    yd = jt(; k = [1.0, 2.0, 5.0], b = [1, 2, 3])
    @test same_table(left_join(xi, yd; by = :k),
        jt(; k = [1.0, 2.0, 3.0], a = [1, 2, 3], b = um(Int)[1, 2, missing]))
    @test same_table(inner_join(xi, yd; by = :k),
        jt(; k = [1.0, 2.0], a = [1, 2], b = [1, 2]))
    @test same_table(right_join(xi, yd; by = :k),
        jt(; k = [1.0, 2.0, 5.0], a = um(Int)[1, 2, missing], b = [1, 2, 3]))
    @test same_table(full_join(xi, yd; by = :k),
        jt(; k = [1.0, 2.0, 3.0, 5.0], a = um(Int)[1, 2, 3, missing],
             b = um(Int)[1, 2, missing, 3]))
    @test same_table(left_join(yd, xi; by = :k),
        jt(; k = [1.0, 2.0, 5.0], b = [1, 2, 3], a = um(Int)[1, 2, missing]))
    # 32-bit floats and small integers
    @test eltype(jcol(inner_join(jt(; k = Float32[1, 2]), jt(; k = [1.0, 3.0]); by = :k),
        :k)) == Float64
    @test eltype(jcol(inner_join(jt(; k = Int8[1, 2]), jt(; k = [1, 3]); by = :k), :k)) ==
        Int
    @test eltype(jcol(inner_join(jt(; k = UInt8[1, 2]), jt(; k = Int8[1, 3]); by = :k),
        :k)) == Int16
    @test same_table(left_join(jt(; k = UInt64[1, UInt64(2)^63]), jt(; k = [1], w = [7]);
        by = :k), jt(; k = Int128[1, Int128(2)^63], w = um(Int)[7, missing]))
    # an integer without an exact float is an error
    big = jt(; k = [2^53 + 1], a = [1])
    @test msg(() -> left_join(big, jt(; k = [2.0^53], b = [1]); by = :k)) ==
        "left_join: an integer key has no exact Float64 value. Got k holds " *
        "9007199254740993. Convert the key columns to one type yourself; Float64 " *
        "holds every integer up to 2^53."
    @test msg(() -> left_join(jt(; k = [2.0^53], b = [1]), big; by = :k)) ==
        "left_join: an integer key has no exact Float64 value. Got k holds " *
        "9007199254740993. Convert the key columns to one type yourself; Float64 " *
        "holds every integer up to 2^53."
    @test msg(() -> inner_join(xi, jt(; k = ["1"], b = [1]); by = :k)) ==
        "inner_join: the values do not combine. Got the key column k: Int64 and " *
        "String. " *
        "Numbers combine with numbers and text with text; any other mix is an error. " *
        "Convert the values to one type first."
    @test msg(() -> inner_join(jt(; k = [true]), jt(; k = [1]); by = :k)) ==
        "inner_join: the values do not combine. Got the key column k: Bool and Int64. " *
        "Numbers combine with numbers and text with text; any other mix is an error. " *
        "Convert the values to one type first."
    # text of different types matches by value
    xs = jt(; k = ["a", "b"], a = [1, 2])
    ys = jt(; k = SubString.(["b", "c"]), b = [3, 4])
    @test same_table(left_join(xs, ys; by = :k),
        jt(; k = ["a", "b"], a = [1, 2], b = um(Int)[missing, 3]))
    @test same_table(full_join(xs, ys; by = :k),
        jt(; k = ["a", "b", "c"], a = um(Int)[1, 2, missing], b = um(Int)[missing, 3, 4]))
    # Symbols are not text, and equal types keep their type
    @test same_table(inner_join(jt(; k = [:a, :b]), jt(; k = [:b], w = [1]); by = :k),
        jt(; k = [:b], w = [1]))
    @test same_table(inner_join(jt(; k = SubString.(["a", "b"])),
        jt(; k = SubString.(["b"]), w = [1]); by = :k),
        jt(; k = SubString.(["b"]), w = [1]))
    # an Any key uses isequal: 1 and 1.0 are one key
    xa = jt(; k = Any[1, "a", 2.0, 3], a = [1, 2, 3, 4])
    ya = jt(; k = Any[1.0, "a", 2.0], b = [1, 2, 3])
    @test same_table(inner_join(xa, ya; by = :k),
        jt(; k = Any[1, "a", 2.0], a = [1, 2, 3], b = [1, 2, 3]))
    # which key columns can hold missing
    xm = jt(; k = um(Int)[1, missing], a = [1, 2])
    ym = jt(; k = [1, 2], b = [1, 2])
    @test eltype(jcol(inner_join(xm, ym; by = :k), :k)) == Int
    @test eltype(jcol(inner_join(xm, ym; by = :k, match_missing = true), :k)) == um(Int)
    # two all-missing key columns
    xo = jt(; k = [missing, missing], a = [1, 2])
    yo = jt(; k = Missing[missing], b = [3])
    for f in (inner_join, left_join, right_join, full_join)
        @test eltype(jcol(f(xo, yo; by = :k), :k)) == Missing
    end
    @test eltype(jcol(left_join(xm, ym; by = :k), :k)) == um(Int)
    @test eltype(jcol(left_join(ym, xm; by = :k), :k)) == um(Int)
    @test eltype(jcol(right_join(xm, ym; by = :k), :k)) == um(Int)
    @test eltype(jcol(full_join(ym, xm; by = :k), :k)) == um(Int)
    @test eltype(jcol(inner_join(ym, ym; by = :k), :k)) == Int
    # a column that is all missing has no type of its own
    xz = jt(; k = Missing[missing, missing], a = [1, 2])
    @test same_table(left_join(xz, ym; by = :k),
        jt(; k = um(Int)[missing, missing], a = [1, 2], b = um(Int)[missing, missing]))
    @test same_table(left_join(xz, xz; by = :k, match_missing = true,
        relationship = :many_to_many),
        jt(; k = Missing[missing, missing, missing, missing], a_x = [1, 1, 2, 2],
             a_y = um(Int)[1, 2, 1, 2]))
end

@testset "join: missing, NaN and signed zero keys" begin
    xm = jt(; k = [1.0, missing, NaN, 0.0, 2.0], a = [1, 2, 3, 4, 5])
    ym = jt(; k = [missing, NaN, -0.0, 2.0, missing], b = [1, 2, 3, 4, 5])
    mm = :many_to_many
    # missing never matches; NaN does; -0.0 is 0.0
    @test same_table(left_join(xm, ym; by = :k, relationship = mm),
        jt(; k = um(Float64)[1.0, missing, NaN, 0.0, 2.0], a = [1, 2, 3, 4, 5],
             b = um(Int)[missing, missing, 2, 3, 4]))
    @test same_table(inner_join(xm, ym; by = :k, relationship = mm),
        jt(; k = [NaN, 0.0, 2.0], a = [3, 4, 5], b = [2, 3, 4]))
    @test same_table(right_join(xm, ym; by = :k, relationship = mm),
        jt(; k = um(Float64)[NaN, 0.0, 2.0, missing, missing],
             a = um(Int)[3, 4, 5, missing, missing], b = [2, 3, 4, 1, 5]))
    @test same_table(full_join(xm, ym; by = :k, relationship = mm),
        jt(; k = um(Float64)[1.0, missing, NaN, 0.0, 2.0, missing, missing],
             a = um(Int)[1, 2, 3, 4, 5, missing, missing],
             b = um(Int)[missing, missing, 2, 3, 4, 1, 5]))
    # match_missing = true: missing is a key like any other
    @test same_table(left_join(xm, ym; by = :k, relationship = mm, match_missing = true),
        jt(; k = um(Float64)[1.0, missing, missing, NaN, 0.0, 2.0],
             a = [1, 2, 2, 3, 4, 5], b = um(Int)[missing, 1, 5, 2, 3, 4]))
    @test same_table(inner_join(xm, ym; by = :k, relationship = mm, match_missing = true),
        jt(; k = um(Float64)[missing, missing, NaN, 0.0, 2.0],
             a = [2, 2, 3, 4, 5], b = [1, 5, 2, 3, 4]))
    @test same_table(full_join(xm, ym; by = :k, relationship = mm, match_missing = true),
        jt(; k = um(Float64)[1.0, missing, missing, NaN, 0.0, 2.0],
             a = um(Int)[1, 2, 2, 3, 4, 5], b = um(Int)[missing, 1, 5, 2, 3, 4]))
    # the left value of a matched key is kept: 0.0, not -0.0
    r = inner_join(jt(; k = [0.0], a = [1]), jt(; k = [-0.0], b = [2]); by = :k)
    @test jcol(r, :k)[1] === 0.0
    r = right_join(jt(; k = [1.0], a = [1]), jt(; k = [-0.0], b = [2]); by = :k)
    @test jcol(r, :k)[1] === -0.0
    # a missing key in a text column and in a two-column key
    xs = jt(; k = um(String)["a", missing, "b"], a = [1, 2, 3])
    ys = jt(; k = um(String)[missing, "b"], b = [1, 2])
    @test same_table(left_join(xs, ys; by = :k),
        jt(; k = um(String)["a", missing, "b"], a = [1, 2, 3],
             b = um(Int)[missing, missing, 2]))
    @test same_table(left_join(xs, ys; by = :k, match_missing = true),
        jt(; k = um(String)["a", missing, "b"], a = [1, 2, 3], b = um(Int)[missing, 1, 2]))
    x2 = jt(; a = [1, 1, 2], b = um(Int)[1, missing, 1], v = [1, 2, 3])
    y2 = jt(; a = [1, 1, 2], b = um(Int)[missing, 1, 1], w = [4, 5, 6])
    @test same_table(left_join(x2, y2; by = [:a, :b]),
        jt(; a = [1, 1, 2], b = um(Int)[1, missing, 1], v = [1, 2, 3],
             w = um(Int)[5, missing, 6]))
    @test same_table(left_join(x2, y2; by = [:a, :b], match_missing = true),
        jt(; a = [1, 1, 2], b = um(Int)[1, missing, 1], v = [1, 2, 3],
             w = um(Int)[5, 4, 6]))
    # missing in the columns that are not keys
    xn = jt(; k = [1, 2], a = um(Int)[missing, 5])
    yn = jt(; k = [2], b = um(Int)[missing])
    @test same_table(full_join(xn, yn; by = :k),
        jt(; k = [1, 2], a = um(Int)[missing, 5], b = um(Int)[missing, missing]))
end

@testset "join: names and suffixes" begin
    x = jt(; k = [1, 2], v = ["a", "b"])
    y = jt(; k = [1, 2], v = ["c", "d"])
    @test same_table(left_join(x, y; by = :k),
        jt(; k = [1, 2], v_x = ["a", "b"], v_y = um(String)["c", "d"]))
    @test same_table(left_join(x, y; by = :k, suffix = ("_l", "_r")),
        jt(; k = [1, 2], v_l = ["a", "b"], v_r = um(String)["c", "d"]))
    @test same_table(left_join(x, y; by = :k, suffix = ["_a", "_b"]),
        jt(; k = [1, 2], v_a = ["a", "b"], v_b = um(String)["c", "d"]))
    @test same_table(left_join(x, y; by = :k, suffix = ("", "_y")),
        jt(; k = [1, 2], v = ["a", "b"], v_y = um(String)["c", "d"]))
    @test same_table(right_join(x, y; by = :k, suffix = ("_x", "")),
        jt(; k = [1, 2], v_x = um(String)["a", "b"], v = ["c", "d"]))
    @test same_table(full_join(x, y; by = :k),
        jt(; k = [1, 2], v_x = um(String)["a", "b"], v_y = um(String)["c", "d"]))
    @test msg(() -> left_join(x, y; by = :k, suffix = ("", ""))) ==
        "left_join: the suffixes make two columns with one name. Got :v. Choose other " *
        "suffixes, for example suffix = (\"_left\", \"_right\"), or rename a column first."
    xc = jt(; k = [1], v = ["a"], v_x = ["z"])
    @test msg(() -> left_join(xc, jt(; k = [1], v = ["c"]); by = :k)) ==
        "left_join: the suffixes make two columns with one name. Got :v_x. Choose " *
        "other suffixes, for example suffix = (\"_left\", \"_right\"), or rename a " *
        "column first."
    @test same_table(left_join(xc, jt(; k = [1], v = ["c"]); by = :k,
        suffix = ("_l", "_r")),
        jt(; k = [1], v_l = ["a"], v_x = ["z"], v_r = um(String)["c"]))
    # a right column named like a left key gets the suffix
    xb = jt(; k = [1, 2], id = ["a", "b"])
    yb = jt(; id = [1, 2], k = ["c", "d"])
    @test same_table(left_join(xb, yb; by = :k => :id),
        jt(; k = [1, 2], id = ["a", "b"], k_y = um(String)["c", "d"]))
    # a clash that is not a key on either side
    @test same_table(inner_join(jt(; k = [1], a = [1]), jt(; k = [1], a = [2], b = [3]);
        by = :k), jt(; k = [1], a_x = [1], a_y = [2], b = [3]))
    # Unicode and spaced names
    u = jt(; var"unit price" = [1.5, 2.5], 名前 = ["a", "b"])
    w = jt(; var"unit price" = [2.5], 名前 = ["z"], 値 = [1])
    r = left_join(u, w; by = Symbol("unit price"))
    @test jn(r) == [Symbol("unit price"), :名前_x, :名前_y, :値]
    @test same_table(inner_join(u, w; by = [Symbol("unit price") => Symbol("unit price")],
        suffix = ("", "_右")), jt(; var"unit price" = [2.5], 名前 = ["b"], 名前_右 = ["z"],
        値 = [1]))
end

@testset "join: zero rows and zero columns" begin
    x = jt(; k = [3, 1, 2, 1], a = ["p", "q", "r", "s"])
    y = jt(; k = [1, 4, 1, 3], b = ["u", "v", "w", "z"])
    x0 = jt(; k = Int[], a = String[])
    y0 = jt(; k = Int[], b = String[])
    @test same_table(left_join(x0, y; by = :k),
        jt(; k = Int[], a = String[], b = um(String)[]))
    @test same_table(inner_join(x0, y; by = :k),
        jt(; k = Int[], a = String[], b = String[]))
    @test same_table(right_join(x0, y; by = :k),
        jt(; k = [1, 4, 1, 3], a = um(String)[missing, missing, missing, missing],
             b = ["u", "v", "w", "z"]))
    @test same_table(full_join(x0, y; by = :k),
        jt(; k = [1, 4, 1, 3], a = um(String)[missing, missing, missing, missing],
             b = um(String)["u", "v", "w", "z"]))
    @test same_table(left_join(x, y0; by = :k),
        jt(; k = [3, 1, 2, 1], a = ["p", "q", "r", "s"],
             b = um(String)[missing, missing, missing, missing]))
    @test same_table(inner_join(x, y0; by = :k),
        jt(; k = Int[], a = String[], b = String[]))
    @test same_table(right_join(x, y0; by = :k),
        jt(; k = Int[], a = um(String)[], b = String[]))
    @test same_table(full_join(x0, y0; by = :k),
        jt(; k = Int[], a = um(String)[], b = um(String)[]))
    # only the key column
    @test same_table(left_join(jt(; k = [1, 2]),
        jt(; k = [2, 3]); by = :k), jt(; k = [1, 2]))
    @test same_table(full_join(jt(; k = [1, 2]), jt(; k = [2, 3]); by = :k),
        jt(; k = [1, 2, 3]))
    # a table with no columns has no key
    @test msg(() -> left_join(Table(), y; by = :k)) ==
        "left_join: a key column is not in the left table. Got :k. " *
        "The table has no columns."
    @test msg(() -> left_join(x, Table(); by = :k)) ==
        "left_join: a key column is not in the right table. Got :k. " *
        "The table has no columns."
    # one row on each side
    @test same_table(full_join(jt(; k = [1], a = [1]), jt(; k = [1], b = [2]); by = :k),
        jt(; k = [1], a = um(Int)[1], b = um(Int)[2]))
end

@testset "join: columns are shared only when they do not change" begin
    x = jt(; k = [3, 1, 2, 1], a = ["p", "q", "r", "s"])
    dim = jt(; k = [1, 2, 3], b = ["u", "v", "w"])
    r = left_join(x, dim; by = :k)
    @test jcol(r, :a) === jcol(x, :a) && jcol(r, :k) === jcol(x, :k)
    @test jcol(r, :b) !== jcol(dim, :b)
    r = inner_join(x, dim; by = :k)
    @test jcol(r, :a) === jcol(x, :a)
    # rows dropped or repeated: copies
    r = inner_join(x, jt(; k = [1], b = ["u"]); by = :k)
    @test jcol(r, :a) !== jcol(x, :a) && jcol(r, :a) == ["q", "s"]
    r = left_join(x, jt(; k = [1, 1], b = [1, 2]); by = :k, relationship = :many_to_many)
    @test jcol(r, :a) !== jcol(x, :a)
    # a converted key is a new column
    r = left_join(x, jt(; k = [1.0, 2.0], b = [1, 2]); by = :k)
    @test jcol(r, :k) !== jcol(x, :k) && jcol(r, :a) === jcol(x, :a)
    # the inputs do not change
    y = jt(; k = [1, 4, 1, 3], b = ["u", "v", "w", "z"])
    for f in (inner_join, left_join, right_join, full_join)
        r = check_input_unchanged(t -> f(t, y; by = :k, relationship = :many_to_many), x)
        check_input_unchanged(t -> f(x, t; by = :k, relationship = :many_to_many), y)
        check_concrete_eltypes(r)
    end
    # mutating the result's own columns leaves the inputs alone
    r = left_join(x, y; by = :k, relationship = :many_to_many)
    jcol(r, :b)[1] = "changed"
    @test jcol(y, :b) == ["u", "v", "w", "z"]
end

@testset "join: columns of other types" begin
    # a range, a view and another package's vector
    xr = jt(; k = 1:4, a = ["p", "q", "r", "s"])
    yv = jt(; k = view([4, 2, 9], 1:2), b = [1.5, 2.5])
    @test same_table(left_join(xr, yv; by = :k),
        jt(; k = [1, 2, 3, 4], a = ["p", "q", "r", "s"],
             b = um(Float64)[missing, 2.5, missing, 1.5]))
    xp = jt(; k = JPooled([1, 2, 1], ["u", "v"]), a = [1, 2, 3])
    yp = jt(; k = JPooled([2, 1], ["u", "v"]), b = [10, 20])
    @test same_table(left_join(xp, yp; by = :k, relationship = :many_to_one),
        jt(; k = ["u", "v", "u"], a = [1, 2, 3], b = um(Int)[20, 10, 20]))
    @test same_table(left_join(xp, jt(; k = ["v"], b = [1]); by = :k),
        jt(; k = ["u", "v", "u"], a = [1, 2, 3], b = um(Int)[missing, 1, missing]))
    # any Tables.jl table goes in; a Table comes out
    nt = (k = [1, 2], b = ["x", "y"])
    rows = [(k = 2, c = 1.5), (k = 3, c = 2.5)]
    r = full_join(nt, rows; by = :k)
    @test r isa Table
    @test same_table(r, jt(; k = [1, 2, 3], b = um(String)["x", "y", missing],
                             c = um(Float64)[missing, 1.5, 2.5]))
end

@testset "join: many rows against a reference" begin
    # a loop over both tables gives the expected rows
    function ref_rows(kind, lk, rk, mm)
        lr, rr = Int[], Int[]
        eq(a, b) = ismissing(a) || ismissing(b) ? (mm && ismissing(a) && ismissing(b)) :
            isequal(a, b)
        seen = fill(false, length(rk))
        for i in eachindex(lk)
            hit = false
            for j in eachindex(rk)
                eq(lk[i], rk[j]) || continue
                hit = true
                seen[j] = true
                push!(lr, i); push!(rr, j)
            end
            hit || kind in (:left, :full) && (push!(lr, i); push!(rr, 0))
        end
        if kind in (:right, :full)
            for j in findall(!, seen)
                push!(lr, 0); push!(rr, j)
            end
        end
        lr, rr
    end
    pick(v, rows) = Union{Missing,eltype(v)}[r == 0 ? missing : v[r] for r in rows]
    rng = StableRNG(2026)
    for trial in 1:30
        n, m = rand(rng, 0:25), rand(rng, 0:25)
        top = rand(rng, (2, 5, 40))
        mk(len) = [rand(rng) < 0.15 ? missing : rand(rng, 1:top) for _ in 1:len]
        lk, rk = Vector{um(Int)}(mk(n)), Vector{um(Int)}(mk(m))
        a, b = collect(1:n), collect(1001:(1000 + m))
        x, y = jt(; k = lk, a = a), jt(; k = rk, b = b)
        for mm in (false, true), kind in (:inner, :left, :right, :full)
            f = getfield(TableOps, Symbol(kind, :_join))
            r = f(x, y; by = :k, relationship = :many_to_many, match_missing = mm)
            lr, rr = ref_rows(kind, lk, rk, mm)
            key = [l == 0 ? rk[q] : lk[l] for (l, q) in zip(lr, rr)]
            @test isequal(jcol(r, :k), key)
            @test isequal(jcol(r, :a), pick(a, lr))
            @test isequal(jcol(r, :b), pick(b, rr))
        end
    end
    # text keys against a Dict
    rng = StableRNG(7)
    words = ["w$i" for i in 1:300]
    lk = rand(rng, words, 2000); rk = rand(rng, words[1:150], 400)
    idx = Dict{String,Vector{Int}}()
    for (j, w) in enumerate(rk)
        push!(get!(idx, w, Int[]), j)
    end
    lr = Int[]; rr = Int[]
    for (i, w) in enumerate(lk), j in get(idx, w, Int[])
        push!(lr, i); push!(rr, j)
    end
    r = inner_join(jt(; k = lk, a = 1:2000), jt(; k = rk, b = 1:400); by = :k,
                   relationship = :many_to_many)
    @test jcol(r, :a) == lr && jcol(r, :b) == rr && jcol(r, :k) == lk[lr]
end

@testset "join: many-to-many must be declared" begin
    x = jt(; k = [3, 1, 2, 1], a = ["p", "q", "r", "s"])
    y = jt(; k = [1, 4, 1, 3], b = ["u", "v", "w", "z"])
    want = "a key occurs more than once on both sides, so the join would multiply " *
        "rows. Got k = 1: 2 rows on the left, 2 rows on the right. Declare " *
        "relationship = :many_to_many if that is intended, or make the keys of one " *
        "side unique first (for example with distinct)."
    for f in (inner_join, left_join, right_join, full_join)
        @test msg(() -> f(x, y; by = :k)) == "$(nameof(f)): " * want
        @test msg(() -> f(y; by = :k)(x)) == "$(nameof(f)): " * want
        @test f(x, y; by = :k, relationship = :many_to_many) isa Table
        @test f(x, y; by = :k, relationship = "many_to_many") isa Table
    end
    # a repeat on one side only is fine
    @test nrow(left_join(x, jt(; k = [1, 3, 5], b = [1, 2, 3]); by = :k)) == 4
    @test nrow(inner_join(jt(; k = [5, 5, 1], a = [1, 2, 3]), jt(; k = [1, 2], b = [1, 2]);
        by = :k)) == 1
    @test nrow(inner_join(jt(; k = [1, 2], a = [1, 2]), jt(; k = [7, 7, 1], b = [1, 2, 3]);
        by = :k)) == 1
    # the message names the first such key
    x2 = jt(; a = [1, 2, 2, 1], b = ["x", "y", "y", "x"], v = 1:4)
    y2 = jt(; a = [2, 1, 1, 2], b = ["y", "x", "x", "y"], w = 1:4)
    @test msg(() -> inner_join(x2, y2; by = [:a, :b])) ==
        "inner_join: a key occurs more than once on both sides, so the join would " *
        "multiply rows. Got a = 1, b = \"x\": 2 rows on the left, 2 rows on the right. " *
        "Declare relationship = :many_to_many if that is intended, or make the keys of " *
        "one side unique first (for example with distinct)."
    # a missing key cannot multiply, unless it matches
    xm = jt(; k = um(Int)[missing, missing], a = [1, 2])
    ym = jt(; k = um(Int)[missing, missing], b = [1, 2])
    @test nrow(inner_join(xm, ym; by = :k)) == 0
    @test msg(() -> inner_join(xm, ym; by = :k, match_missing = true)) ==
        "inner_join: a key occurs more than once on both sides, so the join would " *
        "multiply rows. Got k = missing: 2 rows on the left, 2 rows on the right. " *
        "Declare relationship = :many_to_many if that is intended, or make the keys of " *
        "one side unique first (for example with distinct)."
end

@testset "join: relationship is checked against the data" begin
    ux = jt(; k = [3, 1, 2], a = ["p", "q", "r"])           # unique keys
    uy = jt(; k = [1, 4, 3], b = ["u", "v", "z"])
    dx = jt(; k = [3, 1, 2, 1], a = ["p", "q", "r", "s"])    # k = 1 twice
    dy = jt(; k = [1, 4, 1, 3], b = ["u", "v", "w", "z"])
    for f in (inner_join, left_join, right_join, full_join)
        @test f(ux, uy; by = :k, relationship = :one_to_one) isa Table
        @test f(ux, dy; by = :k, relationship = :one_to_many) isa Table
        @test f(dx, uy; by = :k, relationship = :many_to_one) isa Table
        @test f(dx, dy; by = :k, relationship = :many_to_many) isa Table
        @test f(ux, uy; by = :k, relationship = :many_to_many) isa Table
        @test f(ux, uy; by = :k, relationship = nothing) isa Table
    end
    left = "the left keys are not unique, which relationship = :one_to_many needs. Got " *
        "k = 1 in rows 2 and 4 of the left table. Remove the repeats first (for example " *
        "with distinct), or declare the relationship the data has."
    @test msg(() -> inner_join(dx, uy; by = :k, relationship = :one_to_many)) ==
        "inner_join: " * left
    @test msg(() -> right_join(dx, dy; by = :k, relationship = :one_to_many)) ==
        "right_join: " * left
    @test msg(() -> inner_join(dx, uy; by = :k, relationship = :one_to_one)) ==
        "inner_join: " * replace(left, ":one_to_many" => ":one_to_one")
    right = "the right keys are not unique, which relationship = :many_to_one needs. " *
        "Got k = 1 in rows 1 and 3 of the right table. Remove the repeats first (for " *
        "example with distinct), or declare the relationship the data has."
    @test msg(() -> full_join(ux, dy; by = :k, relationship = :many_to_one)) ==
        "full_join: " * right
    @test msg(() -> left_join(ux, dy; by = :k, relationship = :one_to_one)) ==
        "left_join: " * replace(right, ":many_to_one" => ":one_to_one")
    # the whole table is checked, also unmatched repeats
    @test msg(() -> inner_join(jt(; k = [5, 5, 1], a = [1, 2, 3]),
        jt(; k = [1, 2], b = [1, 2]); by = :k, relationship = :one_to_many)) ==
        "inner_join: the left keys are not unique, which relationship = :one_to_many " *
        "needs. Got k = 5 in rows 1 and 2 of the left table. Remove the repeats first " *
        "(for example with distinct), or declare the relationship the data has."
    # a key with another name, two key columns, a text key
    @test msg(() -> inner_join(ux, jt(; id = [1, 1], b = [1, 2]); by = :k => :id,
        relationship = :many_to_one)) ==
        "inner_join: the right keys are not unique, which relationship = :many_to_one " *
        "needs. Got id = 1 in rows 1 and 2 of the right table. Remove the repeats first " *
        "(for example with distinct), or declare the relationship the data has."
    @test msg(() -> inner_join(jt(; a = [1, 1], b = ["x", "x"]), jt(; a = [1], b = ["x"]);
        by = [:a, :b], relationship = :one_to_many)) ==
        "inner_join: the left keys are not unique, which relationship = :one_to_many " *
        "needs. Got a = 1, b = \"x\" in rows 1 and 2 of the left table. Remove the " *
        "repeats first (for example with distinct), or declare the relationship the " *
        "data has."
    # missing keys are not repeats unless they match
    xm = jt(; k = um(Int)[missing, missing, 1], a = [1, 2, 3])
    ym = jt(; k = um(Int)[1], b = [1])
    @test nrow(left_join(xm, ym; by = :k, relationship = :one_to_one)) == 3
    @test msg(() -> left_join(xm, ym; by = :k, relationship = :one_to_one,
        match_missing = true)) ==
        "left_join: the left keys are not unique, which relationship = :one_to_one " *
        "needs. Got k = missing in rows 1 and 2 of the left table. Remove the repeats " *
        "first (for example with distinct), or declare the relationship the data has."
    @test msg(() -> left_join(ux, uy; by = :k, relationship = :many)) ==
        "left_join: relationship is not one of the allowed values. Got :many. " *
        "Write :one_to_one, :one_to_many, :many_to_one or :many_to_many, or leave it out."
end

@testset "join: the result must fit in memory" begin
    @test TableOps._checksize(:left_join, 10, 3) === nothing
    @test msg(() -> TableOps._checksize(:cross_join, 10^15, 3)) ==
        "cross_join: the result would not fit in memory. Got 1000000000000000 rows with " *
        "3 columns. Join on a key, filter or summarize the tables first, or use " *
        "semi_join."
    # 10^12 rows are refused before anything is allocated
    big = jt(; k = ones(Int, 10^6), a = zeros(10^6))
    @test msg(() -> inner_join(big, jt(; k = ones(Int, 10^6), b = zeros(10^6)); by = :k,
        relationship = :many_to_many)) ==
        "inner_join: the result would not fit in memory. Got 1000000000000 rows with 3 " *
        "columns. Join on a key, filter or summarize the tables first, or use semi_join."
    @test msg(() -> TableOps._checksize(:cross_join, 10^15, 1)) ==
        "cross_join: the result would not fit in memory. Got 1000000000000000 rows with " *
        "1 column. Join on a key, filter or summarize the tables first, or use " *
        "semi_join."
    @test msg(() -> cross_join(jt(; a = 1:10^6), jt(; b = 1:10^6))) ==
        "cross_join: the result would not fit in memory. Got 1000000000000 rows with " *
        "2 columns. Join on a key, filter or summarize the tables first, or use " *
        "semi_join."
end

@testset "semi_join and anti_join" begin
    x = jt(; k = [3, 1, 2, 1], a = ["p", "q", "r", "s"])
    y = jt(; k = [1, 4, 1, 3], b = ["u", "v", "w", "z"])
    # left columns only, in order, each row once
    @test same_table(semi_join(x, y; by = :k), jt(; k = [3, 1, 1], a = ["p", "q", "s"]))
    @test same_table(anti_join(x, y; by = :k), jt(; k = [2], a = ["r"]))
    @test same_table(semi_join(x, jt(; id = [1], z = [0]); by = :k => :id),
        jt(; k = [1, 1], a = ["q", "s"]))
    @test same_table(anti_join(x, jt(; id = [1], z = [0]); by = :k => :id),
        jt(; k = [3, 2], a = ["p", "r"]))
    x2 = jt(; a = [1, 1, 2], b = ["x", "y", "x"], v = [1, 2, 3])
    y2 = jt(; a = [1, 2, 2], b = ["y", "x", "z"])
    @test same_table(semi_join(x2, y2; by = [:a, :b]), jt(; a = [1, 2], b = ["y", "x"],
                                                           v = [2, 3]))
    @test same_table(anti_join(x2, y2; by = [:a, :b]), jt(; a = [1], b = ["x"], v = [1]))
    # keys compare as in the other joins; no conversion
    xi = jt(; k = [1, 2, 3], a = [1, 2, 3])
    r = semi_join(xi, jt(; k = [1.0, 3.0]); by = :k)
    @test same_table(r, jt(; k = [1, 3], a = [1, 3]))
    @test same_table(anti_join(jt(; k = ["a", "b"]), jt(; k = SubString.(["b"])); by = :k),
        jt(; k = ["a"]))
    @test msg(() -> semi_join(jt(; k = [2^53 + 1]), jt(; k = [2.0^53]); by = :k)) ==
        "semi_join: an integer key has no exact Float64 value. Got k holds " *
        "9007199254740993. Convert the key columns to one type yourself; Float64 " *
        "holds every integer up to 2^53."
    # missing and NaN
    xm = jt(; k = [1.0, missing, NaN, 0.0], a = [1, 2, 3, 4])
    ym = jt(; k = [missing, NaN, -0.0], b = [1, 2, 3])
    @test same_table(semi_join(xm, ym; by = :k),
        jt(; k = um(Float64)[NaN, 0.0], a = [3, 4]))
    @test same_table(anti_join(xm, ym; by = :k),
        jt(; k = um(Float64)[1.0, missing], a = [1, 2]))
    @test same_table(semi_join(xm, ym; by = :k, match_missing = true),
        jt(; k = um(Float64)[missing, NaN, 0.0], a = [2, 3, 4]))
    @test same_table(anti_join(xm, ym; by = :k, match_missing = true),
        jt(; k = um(Float64)[1.0], a = [1]))
    # zero rows, and everything kept shares the columns
    @test same_table(semi_join(x, jt(; k = Int[]); by = :k), jt(; k = Int[], a = String[]))
    r = anti_join(x, jt(; k = Int[]); by = :k)
    @test same_table(r, x) && jcol(r, :a) === jcol(x, :a) && r !== x
    r = semi_join(x, y; by = :k)
    @test jcol(r, :a) !== jcol(x, :a)
    @test same_table(semi_join(jt(; k = Int[], a = String[]), y; by = :k),
        jt(; k = Int[], a = String[]))
    # errors
    @test msg(() -> semi_join(x, y)) ==
        "semi_join: by is required. Got by was not given (shared columns: :k). " *
        "Name the key columns, for example by = :k; a join never guesses its key."
    @test msg(() -> anti_join(x, y; by = :kk)) ==
        "anti_join: a key column is not in the left table. Got :kk. " *
        "Available columns: :k, :a."
    @test msg(() -> anti_join(x, y; by = :k, match_missing = "yes")) ==
        "anti_join: match_missing must be true or false. Got \"yes\". " *
        "Write match_missing = true or match_missing = false."
    @test_throws MethodError semi_join(x, y; by = :k, relationship = :one_to_one)
    @test_throws MethodError anti_join(x, y; by = :k, suffix = ("_a", "_b"))
    # the inputs do not change
    for f in (semi_join, anti_join)
        check_input_unchanged(t -> f(t, y; by = :k), x)
        check_input_unchanged(t -> f(x, t; by = :k), y)
        check_concrete_eltypes(f(x, y; by = :k))
    end
end

@testset "cross_join" begin
    x = jt(; a = [1, 2])
    y = jt(; b = ["x", "y", "z"])
    @test same_table(cross_join(x, y),
        jt(; a = [1, 1, 1, 2, 2, 2], b = ["x", "y", "z", "x", "y", "z"]))
    @test same_table(cross_join(jt(; a = [1, 2]), jt(; a = ["x", "y"])),
        jt(; a_x = [1, 1, 2, 2], a_y = ["x", "y", "x", "y"]))
    @test same_table(
        cross_join(jt(; a = [1, 2]), jt(; a = ["x", "y"]); suffix = ("_l", "_r")),
        jt(; a_l = [1, 1, 2, 2], a_r = ["x", "y", "x", "y"]))
    @test same_table(
        cross_join(jt(; a = [1], c = [2]), jt(; a = ["x"]); suffix = ["", "_r"]),
        jt(; a = [1], c = [2], a_r = ["x"]))
    @test msg(() -> cross_join(jt(; a = [1]), jt(; a = [2]); suffix = ("", ""))) ==
        "cross_join: the suffixes make two columns with one name. Got :a. Choose other " *
        "suffixes, for example suffix = (\"_left\", \"_right\"), or rename a column first."
    @test msg(() -> cross_join(x, y; suffix = "_x")) ==
        "cross_join: suffix must be two strings. Got \"_x\". " *
        "Write suffix = (\"_x\", \"_y\")."
    # no rows: the columns and their types stay
    @test same_table(cross_join(jt(; a = Int[]), y), jt(; a = Int[], b = String[]))
    @test same_table(cross_join(x, jt(; b = String[])), jt(; a = Int[], b = String[]))
    @test same_table(cross_join(Table(), y), jt(; b = String[]))
    @test same_table(cross_join(x, Table()), jt(; a = Int[]))
    @test nrow(cross_join(Table(), Table())) == 0
    # an unchanged column is shared; the rest are new
    one = jt(; a = [1, 2, 3])
    r = cross_join(one, jt(; b = ["x"]))
    @test jcol(r, :a) === jcol(one, :a) && jcol(r, :b) == ["x", "x", "x"]
    # missing values are values here
    @test same_table(cross_join(jt(; a = um(Int)[missing]), jt(; b = [1.5])),
        jt(; a = um(Int)[missing], b = [1.5]))
    # the size is checked before anything is allocated
    big = jt(; a = zeros(10^6))
    @test msg(() -> cross_join(big, jt(; b = zeros(10^6)))) ==
        "cross_join: the result would not fit in memory. Got 1000000000000 rows with 2 " *
        "columns. Join on a key, filter or summarize the tables first, or use semi_join."
    check_input_unchanged(t -> cross_join(t, y), x)
    check_input_unchanged(t -> cross_join(x, t), y)
    check_concrete_eltypes(cross_join(x, y))
    @test msg(() -> cross_join(x, 3)) ==
        "cross_join: input is not a Tables.jl table. Got Int64. Pass a NamedTuple of " *
        "vectors, a vector of NamedTuples or another Tables.jl table; collect a " *
        "generator first: Table(collect(x))."
end

@testset "joins of a panel" begin
    gf(x, f) = getfield(x, f)
    p = PanelTable((store = ["B", "A", "A", "B"], date = [2, 3, 1, 1],
                    x = [20.0, 30.0, 10.0, 5.0]); id = :store, time = :date)
    info = jt(; store = ["A", "B"], region = ["N", "S"])
    rebuilt(r) = PanelTable(as_table(r); id = gf(r, :id), time = gf(r, :time))
    # inner, left, semi and anti keep the panel
    r = left_join(p, info; by = :store)
    @test r isa PanelTable && gf(r, :id) == [:store] && gf(r, :time) == :date
    @test same_table(as_table(r), jt(; store = ["A", "A", "B", "B"], date = [1, 3, 1, 2],
        x = [10.0, 30.0, 5.0, 20.0], region = um(String)["N", "N", "S", "S"]))
    @test same_table(r, rebuilt(r))
    r = inner_join(p, jt(; store = ["A"], w = [9]); by = :store)
    @test r isa PanelTable && same_table(as_table(r),
        jt(; store = ["A", "A"], date = [1, 3], x = [10.0, 30.0], w = [9, 9]))
    @test same_table(r, rebuilt(r))
    r = semi_join(p, jt(; store = ["B"]); by = :store)
    @test r isa PanelTable && as_table(r).x == [5.0, 20.0] && same_table(r, rebuilt(r))
    r = anti_join(p, jt(; store = ["B"]); by = :store)
    @test r isa PanelTable && as_table(r).x == [10.0, 30.0] && same_table(r, rebuilt(r))
    # a key on the time column, a key renamed on the right
    r = inner_join(p, jt(; d = [1], z = ["one"]); by = :date => :d)
    @test r isa PanelTable && as_table(r).store == ["A", "B"] && same_table(r, rebuilt(r))
    @test left_join(p, jt(; s = ["A"], w = [1]); by = :store => :s) isa PanelTable
    # a key of another type changes the id column type
    p32 = PanelTable((id = Int32[2, 1, 1], t = [1, 1, 2]); id = :id, time = :t)
    r = left_join(p32, jt(; id = [1, 2], w = ["a", "b"]); by = :id)
    @test r isa PanelTable && eltype(as_table(r).id) == Int && same_table(r, rebuilt(r))
    # right, full and cross give a plain table
    for r in (right_join(p, info; by = :store), full_join(p, info; by = :store),
              cross_join(p, info))
        @test r isa Table && !(r isa PanelTable)
    end
    @test nrow(cross_join(p, info)) == 8
    # a panel on the right is only a table
    r = left_join(info, p; by = :store, relationship = :one_to_many)
    @test r isa Table && nrow(r) == 4 && names(r) == [:store, :region, :date, :x]
    # a many-match would repeat an (id, time) pair
    two = jt(; store = ["A", "A"], w = [1, 2])
    want = "a left row matches several right rows, so the result would hold an " *
        "(id, time) pair twice. Got store = \"A\", date = 1 in row 1. A panel has one " *
        "row for each pair: make the keys of the right table unique first (for " *
        "example with distinct), or call as_table first."
    @test msg(() -> left_join(p, two; by = :store, relationship = :many_to_many)) ==
        "left_join: " * want
    @test msg(() -> inner_join(p, two; by = :store, relationship = :many_to_many)) ==
        "inner_join: " * want
    @test left_join(as_table(p), two; by = :store, relationship = :many_to_many) isa Table
    @test nrow(right_join(p, two; by = :store, relationship = :many_to_many)) == 4
    # a suffix must not rename the id or the time column
    @test msg(() -> left_join(p, jt(; store = ["A"], date = [5]); by = :store)) ==
        "left_join: the suffix would rename a column that the panel or the groups " *
        "need. Got :date. Rename the column in the right table first, for example " *
        "rename(y, new_name = :date)."
    @test jn(as_table(left_join(p, jt(; store = ["A"], x = [5]); by = :store))) ==
        [:store, :date, :x_x, :x_y]
    @test same_table(as_table(left_join(p, jt(; store = ["A"], date = [5]); by = :store,
        suffix = ("", "_y"))), jt(; store = ["A", "A", "B", "B"], date = [1, 3, 1, 2],
        x = [10.0, 30.0, 5.0, 20.0], date_y = um(Int)[5, 5, missing, missing]))
    # the input panel does not change
    check_panel_unchanged(q -> left_join(q, info; by = :store), p)
    check_panel_unchanged(q -> anti_join(q, info; by = :store), p)
    # one series and no rows
    p1 = PanelTable((t = [2, 1], x = [1.0, 2.0]); time = :t)
    r = left_join(p1, jt(; x = [1.0], z = [9]); by = :x)
    @test r isa PanelTable && isequal(as_table(r).z, um(Int)[missing, 9])
    pe = PanelTable((s = String[], t = Int[]); id = :s, time = :t)
    r = left_join(pe, jt(; s = ["a"], w = [1]); by = :s)
    @test r isa PanelTable && nrow(as_table(r)) == 0 && nseries(r) == 0
end

@testset "joins of a grouped table" begin
    gt = group_by(jt(; g = ["b", "a", "b", "c"], k = [1, 2, 3, 4]), :g)
    y = jt(; k = [1, 3, 4], w = [10, 30, 40])
    r = left_join(gt, y; by = :k)
    @test r isa GroupedTable && getfield(r, :keys) == [:g]
    @test same_table(r, group_by(left_join(ungroup(gt), y; by = :k), :g))
    r = inner_join(gt, jt(; k = [2, 3], w = [1, 2]); by = :k)
    @test same_table(r, group_by(inner_join(ungroup(gt), jt(; k = [2, 3], w = [1, 2]);
        by = :k), :g))
    @test getfield(getfield(r, :index), :ngroups) == 2
    r = semi_join(gt, jt(; k = [3]); by = :k)
    @test same_table(r, group_by(jt(; g = ["b"], k = [3]), :g))
    r = anti_join(gt, jt(; k = [3]); by = :k)
    @test same_table(r, group_by(jt(; g = ["b", "a", "c"], k = [1, 2, 4]), :g))
    # a repeated left row repeats its group
    r = left_join(gt, jt(; k = [1, 1], w = [1, 2]); by = :k, relationship = :many_to_many)
    @test same_table(r, group_by(left_join(ungroup(gt), jt(; k = [1, 1], w = [1, 2]);
        by = :k, relationship = :many_to_many), :g))
    # a grouped table on the right is only a table
    r = left_join(jt(; k = [1, 2]), gt; by = :k)
    @test r isa Table && names(r) == [:k, :g]
    # the result of right, full and cross has no groups
    for (f, verb) in ((right_join, "right_join"), (full_join, "full_join"))
        @test msg(() -> f(gt, y; by = :k)) ==
            "$verb: the result does not keep the groups. Got a grouped table. " *
            "Call ungroup first, join, and call group_by again after."
    end
    @test msg(() -> cross_join(gt, y)) ==
        "cross_join: the result does not keep the groups. Got a grouped table. " *
        "Call ungroup first, join, and call group_by again after."
    # a suffix must not rename a group column
    @test msg(() -> left_join(gt, jt(; k = [1], g = ["z"]); by = :k)) ==
        "left_join: the suffix would rename a column that the panel or the groups " *
        "need. Got :g. Rename the column in the right table first, for example " *
        "rename(y, new_name = :g)."
    check_grouped_input_unchanged(q -> left_join(q, y; by = :k), gt)
    # a grouped panel stays a grouped panel
    p = PanelTable((store = ["A", "A", "B"], date = [1, 2, 1], x = [1.0, 2.0, 3.0]);
        id = :store, time = :date)
    gp = group_by(p, :store)
    r = left_join(gp, jt(; store = ["A", "B"], z = [1, 2]); by = :store)
    @test r isa GroupedTable && getfield(r, :parent) isa PanelTable
    @test getfield(r, :keys) == [:store]
    r = anti_join(gp, jt(; store = ["A"]); by = :store)
    @test getfield(r, :parent) isa PanelTable && nrow(r) == 1
    @test msg(() -> left_join(gp, jt(; store = ["A", "A"], z = [1, 2]); by = :store,
        relationship = :many_to_many)) ==
        "left_join: a left row matches several right rows, so the result would hold an " *
        "(id, time) pair twice. Got store = \"A\", date = 1 in row 1. A panel has one " *
        "row for each pair: make the keys of the right table unique first (for " *
        "example with distinct), or call as_table first."
end

@testset "join: function, pipe and macro forms" begin
    x = jt(; k = [3, 1, 2, 1], a = ["p", "q", "r", "s"])
    y = jt(; k = [1, 4, 1, 3], b = ["u", "v", "w", "z"])
    mm = :many_to_many
    for f in (inner_join, left_join, right_join, full_join)
        r = check_forms_agree(f, x, y; by = :k, relationship = mm)
        @test same_table(r, f(x, y; by = :k, relationship = mm))
        r = check_forms_agree(f, x, y; by = :k, relationship = mm, match_missing = true,
            suffix = ("_l", "_r"))
        check_concrete_eltypes(r)
    end
    check_forms_agree(semi_join, x, y; by = :k)
    check_forms_agree(anti_join, x, y; by = :k, match_missing = true)
    check_forms_agree(cross_join, x, y)
    check_forms_agree(cross_join, x, y; suffix = ("_l", "_r"))
    # the pipe form is a function of the first table
    f = left_join((k = [1], b = ["u"]); by = :k)
    @test f isa Function && same_table(f(x), left_join(x, y; by = :k, relationship = mm) |>
        t -> left_join(x, jt(; k = [1], b = ["u"]); by = :k, relationship = mm))
    @test same_table(x |> inner_join(y; by = :k, relationship = mm) |>
        semi_join(jt(; k = [1]); by = :k), jt(; k = [1, 1, 1, 1], a = ["q", "q", "s", "s"],
        b = ["u", "w", "u", "w"]))
    @test same_table((k = [1, 1], a = [1, 2]) |> left_join(y; by = :k, relationship = mm),
        jt(; k = [1, 1, 1, 1], a = [1, 1, 2, 2], b = um(String)["u", "w", "u", "w"]))

    exp = left_join(x, y; by = :k, relationship = mm)
    @check_macro(exp, @left_join(x, y; by = :k, relationship = mm))
    @check_macro(inner_join(x, y; by = :k, relationship = mm),
        @inner_join(x, y; by = :k, relationship = mm))
    @check_macro(right_join(x, y; by = :k, relationship = mm, suffix = ("_l", "_r")),
        @right_join(x, y; by = :k, relationship = mm, suffix = ("_l", "_r")))
    @check_macro(full_join(x, y; by = [:k => :k], relationship = mm),
        @full_join(x, y; by = [:k => :k], relationship = mm))
    @check_macro(semi_join(x, y; by = :k), @semi_join(x, y; by = :k))
    @check_macro(anti_join(x, y; by = :k, match_missing = true),
        @anti_join(x, y; by = :k, match_missing = true))
    @check_macro(cross_join(x, y), @cross_join(x, y))
    # macros take values, not columns
    key = :k
    @test same_table(@left_join(x, y; by = key, relationship = mm), exp)
    mk() = y
    @test same_table(@left_join(x, mk(); by = :k, relationship = mm), exp)
    @test same_table(x |> @left_join(mk(); by = :k, relationship = mm), exp)
    @test @left_join(mk(); by = :k, relationship = mm) isa Function
    @test same_table(@where(@left_join(x, y; by = :k, relationship = mm), b == "z"),
        jt(; k = [3], a = ["p"], b = um(String)["z"]))
    @test :left_join in TableOps._TABLEFNS && :cross_join in TableOps._TABLEFNS
    @test same_table(x |> @semi_join(y; by = :k) |> @anti_join(jt(; k = [3]); by = :k),
        jt(; k = [1, 1], a = ["q", "s"]))
    # Base does not export the names, so they cannot clash
    for n in (:inner_join, :left_join, :right_join, :full_join, :semi_join, :anti_join,
              :cross_join)
        @test !Base.isexported(Base, n)
    end
end

@testset "join: inner functions are type-stable" begin
    lc = [3, 1, 0, 1]
    rc = [1, 2, 1, 3]
    rcnt = TableOps._count(rc, 3)
    lcnt = TableOps._count(lc, 3)
    @test rcnt == [2, 1, 1] && lcnt == [2, 0, 1]
    @test @inferred(TableOps._count(rc, 3)) isa Vector{Int}
    lr, rr = @inferred TableOps._expandrows(lc, rc, rcnt, lcnt, true, true, 7)
    @test lr == [1, 2, 2, 3, 4, 4, 0] && rr == [4, 1, 3, 0, 1, 3, 2]
    @test @inferred(TableOps._outsize(lc, rc, rcnt, lcnt, true, true)) == 7
    @test @inferred(TableOps._semirows(lc, rc, 3, true)) == [1, 2, 4]
    @test @inferred(TableOps._semirows(lc, rc, 3, false)) == [3]
    col = ["a", "b", "c", "d"]
    @test @inferred(TableOps._gather0(um(String), col, [2, 0, 4])) isa Vector{um(String)}
    @test isequal(TableOps._gather0(um(String), col, [2, 0, 4]), ["b", missing, "d"])
    @test @inferred(TableOps._keyboth(Int, [1, 2], [3, 4], [1, 0, 2], [0, 2, 0])) ==
        [1, 4, 2]
    @test @inferred(TableOps._isidentity([1, 2, 3], 3))
    @test !TableOps._isidentity([1, 3], 2) && !TableOps._isidentity([1, 2], 3)
    @test @inferred(TableOps._pick([1, 2, 3], [3, 3])) == [3, 3]
    for col in ([1, 2, 3], Float64[1, 2, 3], ["a", "b", "c"], um(Int)[1, missing, 3])
        c = @inferred TableOps._codes2(col, col, false)
        @test c isa Tuple{Vector{Int},Vector{Int},Int}
    end
end

isdefined(@__MODULE__, :same_table) || include("checks.jl")
import Tables, CSV, Arrow, DataFrames

@testset "compat" begin
    t = Table(; id = [1, 2, 3], name = ["a", "b", "c"], x = [1.5, missing, 3.0])

    @test isequal(Table(Tables.columntable(t)), t)
    @test isequal(Table(Tables.rowtable(t)), t)
    eltypes(x) = Type[eltype(col) for col in getfield(x, :columns)]
    want = Type[Int, String, Union{Missing,Float64}]
    @test eltypes(Table(Tables.columntable(t))) == want
    @test eltypes(Table(Tables.rowtable(t))) == want

    c = Table(CSV.File(IOBuffer("id,name\n1,a\n2,b\n")))
    @test names(c) == [:id, :name] && c.id == [1, 2] && c.name == ["a", "b"]
    b = IOBuffer(); CSV.write(b, t)
    tc = Table(CSV.File(IOBuffer(take!(b))))
    @test isequal(tc, t)                       # CSV strings are its own vector type
    @test eltype(tc.id) == Int && eltype(tc.x) == Union{Missing,Float64}
    @test eltype(tc.name) <: AbstractString

    a = IOBuffer(); Arrow.write(a, t); seekstart(a)
    ta = Table(Arrow.Table(a))
    @test isequal(ta.x, t.x) && ta.name == t.name

    df = DataFrames.DataFrame(t)
    @test isequal(Table(df), t)
    @test eltypes(Table(df)) == want
    @test getfield(Table(df), :columns)[1] === df.id
    @test isequal(DataFrames.DataFrame(Table(df)), df)

    @testset "zero rows" begin
        z = Table(; a = Int[], b = String[], c = Union{Missing,Float64}[])
        zd = Table(DataFrames.DataFrame(z))
        @test names(zd) == [:a, :b, :c] && nrow(zd) == 0
        @test eltype(zd.a) == Int && eltype(zd.b) == String
        @test eltype(zd.c) == Union{Missing,Float64}
        @test isequal(zd, z)

        io = IOBuffer(); Arrow.write(io, z); seekstart(io)
        za = Table(Arrow.Table(io))
        @test names(za) == [:a, :b, :c] && nrow(za) == 0
        @test eltype(za.a) == Int && eltype(za.b) == String
        @test eltype(za.c) == Union{Missing,Float64}
    end

    @testset "Unicode and spaced names" begin
        u = Table(; var"unit price" = [1.5, 2.5], 名前 = ["a", "b"])
        ud = DataFrames.DataFrame(u)
        @test DataFrames.names(ud) == ["unit price", "名前"]
        @test isequal(Table(ud), u)

        io = IOBuffer(); Arrow.write(io, u); seekstart(io)
        ua = Table(Arrow.Table(io))
        @test names(ua) == [Symbol("unit price"), :名前]
        @test ua.var"unit price" == [1.5, 2.5] && ua.名前 == ["a", "b"]
    end

    @testset "all-missing column" begin
        m = Table(; k = [1, 2], v = Union{Missing,Int}[missing, missing])
        md = DataFrames.DataFrame(m)
        @test eltype(md.v) == Union{Missing,Int}
        mb = Table(md)
        @test isequal(mb, m)
        @test eltype(mb.v) == Union{Missing,Int} && all(ismissing, mb.v)
    end

    @testset "copycols = false shares vectors" begin
        d = DataFrames.DataFrame(t; copycols = false)
        @test d.id === t.id && d.name === t.name && d.x === t.x
    end

    @testset "columntable keeps missing eltype" begin
        ct = Tables.columntable(t)
        @test eltype(ct.x) == Union{Missing,Float64}
        @test ct.x === t.x
        @test isequal(ct.x, [1.5, missing, 3.0])
    end

    @testset "verbs on foreign tables" begin
        df = DataFrames.DataFrame(a = [1, 2], b = ["x", "y"])
        cc_(x) = getfield(Table(x), :columns)
        r = mutate(select(df, :a, :b), c = :a => each(x -> x + 1))
        @test r isa Table
        @test isequal(DataFrames.DataFrame(r),
            DataFrames.DataFrame(a = [1, 2], b = ["x", "y"], c = [2, 3]))
        @test cc_(select(df, :a))[1] === df.a                    # shared with the source
        ct = Table(CSV.File(IOBuffer("id,name\n1,a\n2,b\n")))
        @test names(rename(ct; key = :id)) == [:key, :name]
        a = IOBuffer(); Arrow.write(a, Table(; x = [1.5, missing])); seekstart(a)
        at = Arrow.Table(a)
        @test isequal(pull(at, :x), [1.5, missing])
        w = DataFrames.DataFrame(z = [1, 2])
        @test msg(() -> mutate(df; c = w)) ==
            "mutate: a value is a whole table. Got " * TableOps._fmt_value(w) *
            ". To add one of its columns write name = pull(other, :col); " *
            "to combine tables use a join."
        @test startswith(msg(() -> mutate(df; c = :a => (_ -> w))),
            "mutate: a value is a whole table. Got ")
        y = pull(mutate(at; y = :x => each(x -> x)), :y)
        @test eltype(y) == Union{Missing,Float64} && isequal(y, [1.5, missing])
    end

    @testset "row verbs on foreign tables" begin
        df = DataFrames.DataFrame(a = [3, 1, 2, 1], b = ["x", "y", "z", "w"])
        r = where(df, :a => each(>(1)))
        @test r isa Table
        @test isequal(DataFrames.DataFrame(r),
            DataFrames.DataFrame(a = [3, 2], b = ["x", "z"]))
        r = arrange(df, :a, desc(:b))
        @test r isa Table
        @test isequal(DataFrames.DataFrame(r),
            DataFrames.DataFrame(a = [1, 1, 2, 3], b = ["y", "w", "z", "x"]))
        @test df.a == [3, 1, 2, 1]                       # input unchanged

        cf = CSV.File(IOBuffer("k,v\n1,a\n2,b\n1,c\n2,d\n3,e\n"))
        r = distinct(cf, :k)
        @test r isa Table
        @test r.k == [1, 2, 3] && names(r) == [:k]
        r = distinct(cf, :k; keep_all = true)
        @test r.k == [1, 2, 3] && r.v == ["a", "b", "e"]

        src = Table(; k = [3, 1, 2, 4], x = [3.0, missing, 1.0, 2.0],
            s = ["p", "q", "r", "s"])
        io = IOBuffer(); Arrow.write(io, src); seekstart(io)
        at = Arrow.Table(io)
        h = slice_head(at; n = 2)
        @test h isa Table
        @test isequal(collect(h.x), [3.0, missing]) && collect(h.s) == ["p", "q"]
        m = slice_min(at, :x; n = 2)
        @test collect(m.k) == [2, 4] && collect(m.x) == [1.0, 2.0]
        @test collect(m.s) == ["r", "s"]
        @test eltype(m.x) == Union{Missing,Float64}
        for res in (h, m), col in getfield(res, :columns)
            @test col isa Vector                  # no Arrow buffer is kept
        end
    end
end

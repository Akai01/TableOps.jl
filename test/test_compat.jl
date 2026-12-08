isdefined(@__MODULE__, :same_table) || include("checks.jl")
import Tables, CSV, Arrow, DataFrames, Dates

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

    @testset "grouping on foreign tables" begin
        plain(x) = all(c -> c isa Vector, getfield(x, :columns))
        df = DataFrames.DataFrame(g = ["b", "a", "b", "a"], x = [1, 2, 3, 4])
        keep = deepcopy(df)
        gd = group_by(df, :g)
        @test gd isa GroupedTable
        r = summarize(gd; n = :x => length, s = :x => sum)
        @test r isa Table && plain(r)
        @test isequal(DataFrames.DataFrame(r),
            DataFrames.DataFrame(g = ["a", "b"], n = [2, 2], s = [6, 4]))
        r = mutate(gd; c = :x => cumsum)
        @test r isa GroupedTable && plain(ungroup(r))
        @test isequal(DataFrames.DataFrame(ungroup(r)),
            DataFrames.DataFrame(g = ["b", "a", "b", "a"], x = [1, 2, 3, 4],
                c = [1, 2, 4, 6]))
        r = where(gd, :x => each(>(1)))
        @test r isa GroupedTable && plain(ungroup(r))
        @test isequal(DataFrames.DataFrame(ungroup(r)),
            DataFrames.DataFrame(g = ["a", "b", "a"], x = [2, 3, 4]))
        r = slice_head(gd; n = 1)
        @test r isa GroupedTable && plain(ungroup(r))
        @test isequal(DataFrames.DataFrame(ungroup(r)),
            DataFrames.DataFrame(g = ["a", "b"], x = [2, 1]))
        r = distinct(gd, :g)
        @test r isa GroupedTable && plain(ungroup(r))
        @test isequal(DataFrames.DataFrame(ungroup(r)),
            DataFrames.DataFrame(g = ["b", "a"]))
        r = tally(gd)
        @test r isa Table && plain(r)
        @test isequal(DataFrames.DataFrame(r),
            DataFrames.DataFrame(g = ["a", "b"], n = [2, 2]))
        @test isequal(DataFrames.DataFrame(gd), df)
        @test Tables.columntable(gd) == (g = ["b", "a", "b", "a"], x = [1, 2, 3, 4])
        @test isequal(df, keep)                          # input unchanged

        cf = CSV.File(IOBuffer("g,x\nb,1\na,2\nb,3\n"))
        r = summarize(group_by(cf, :g); n = :x => length, s = :x => sum)
        @test r isa Table && plain(r)
        @test names(r) == [:g, :n, :s] && r.g == ["a", "b"]
        @test r.n == [1, 2] && r.s == [2, 4]
        r = where(group_by(cf, :g), :x => each(>(1)))
        @test r isa GroupedTable && plain(ungroup(r))
        @test ungroup(r).g == ["a", "b"] && ungroup(r).x == [2, 3]

        src = Table(; g = Union{Missing,Int}[1, missing, 1, 2],
            x = [1.5, missing, 3.0, 4.0])
        io = IOBuffer(); Arrow.write(io, src); seekstart(io)
        at = Arrow.Table(io)
        r = summarize(group_by(at, :g); n = :x => length, s = :x => sum)
        @test r isa Table && plain(r)
        @test isequal(r.g, [1, 2, missing]) && r.n == [2, 1, 1]
        @test isequal(r.s, [4.5, 4.0, missing])
        @test eltype(r.g) == Union{Missing,Int}
        r = slice_head(group_by(at, :g); n = 1)       # group by group
        @test r isa GroupedTable && plain(ungroup(r))
        @test isequal(ungroup(r).g, [1, 2, missing])
        @test isequal(ungroup(r).x, [1.5, 4.0, missing])
        @test isequal(Table(at), src)                    # input unchanged
    end
end
@testset "compat: panels" begin
    csv = "store,date,x\nb,2020-01-02,2.5\na,2020-01-01,1.5\nb,2020-01-01,\n"
    cf = CSV.File(IOBuffer(csv))
    p = PanelTable(cf; id = :store, time = :date)
    @test p isa PanelTable && p.store == ["a", "b", "b"]
    @test p.date == [Dates.Date(2020, 1, 1), Dates.Date(2020, 1, 1), Dates.Date(2020, 1, 2)]
    @test isequal(p.x, [1.5, missing, 2.5]) && eltype(p.x) == Union{Missing,Float64}
    r = mutate(p; prev = :x => lag)
    @test isequal(r.prev, [missing, missing, missing])
    df = DataFrames.DataFrame(p)
    @test DataFrames.names(df) == ["store", "date", "x"] && df.store == p.store
    p2 = PanelTable(df; id = :store, time = :date)
    @test isequal(p2, p)
    @test getfield(getfield(p2, :table), :columns)[1] === df.store       # sorted: shared
    shuffled = DataFrames.DataFrame(store = ["b", "a"], date = [2, 1], x = [1.0, 2.0])
    ps = PanelTable(shuffled; id = :store, time = :date)
    @test ps.store == ["a", "b"] && shuffled.store == ["b", "a"]
    s = summarize(group_by(p, :store); m = :x => (x -> count(!ismissing, x)))
    @test s isa PanelTable && DataFrames.DataFrame(s).m == [1, 0, 1]
    io = IOBuffer(); Arrow.write(io, as_table(p)); seekstart(io)
    pa = PanelTable(Arrow.Table(io); id = :store, time = :date)
    @test isequal(pa, p) && nseries(pa) == 2
end
@testset "compat: gaps" begin
    csv = "store,date,x\na,2020-01-01,1.5\na,2020-01-04,2.5\n"
    p = PanelTable(CSV.File(IOBuffer(csv)); id = :store, time = :date)
    @test has_gaps(p; step = Dates.Day(1))
    r = fill_gaps(p; step = Dates.Day(1), fill = (x = 0.0,))
    d = DataFrames.DataFrame(r)
    @test d.date == [Dates.Date(2020, 1, k) for k in 1:4] && d.x == [1.5, 0.0, 0.0, 2.5]
    @test fill_gaps(r; step = Dates.Day(1)) === r
    df = DataFrames.DataFrame(store = ["a", "a"], date = [1, 3], x = [1.0, 2.0])
    gap = PanelTable(df; id = :store, time = :date)
    @test DataFrames.DataFrame(fill_gaps(gap; step = 1)).date == [1, 2, 3]
end

@testset "compat: joins" begin
    csv = Table(CSV.File(IOBuffer("k,v\nab,1\ncd,2\nef,3\n")))
    t = Table(; k = ["ab", "zz", "ef"], w = [1.5, 2.5, 3.5])
    # text keys of any string type match
    r = left_join(csv, t; by = :k)
    @test r isa Table && r.k == ["ab", "cd", "ef"] && eltype(r.k) == String
    @test isequal(r.w, [1.5, missing, 3.5]) && r.v == [1, 2, 3]
    @test eltype(inner_join(csv, csv; by = :k, suffix = ("_l", "_r")).k) == eltype(csv.k)

    a = IOBuffer(); Arrow.write(a, Table(; k = ["cd", "ab"], n = [20, 10])); seekstart(a)
    ta = Table(Arrow.Table(a))
    r = inner_join(ta, csv; by = :k)
    @test r.k == ["cd", "ab"] && r.n == [20, 10] && r.v == [2, 1]

    df = DataFrames.DataFrame(k = ["ab", "cd"], x = [1, 2])
    r = left_join(df, t; by = :k)
    @test r isa Table && r.x == [1, 2] && isequal(r.w, [1.5, missing])
    @test isequal(DataFrames.DataFrame(r), DataFrames.DataFrame(k = ["ab", "cd"],
        x = [1, 2], w = [1.5, missing]))
    @test semi_join(df, t; by = :k).k == ["ab"] && anti_join(df, t; by = :k).k == ["cd"]
    @test nrow(cross_join(df, DataFrames.DataFrame(z = [1, 2, 3]))) == 6
    # rows of NamedTuples, and a DataFrame on the right
    rows = [(k = "ab", y = 1), (k = "cd", y = 2)]
    r = full_join(rows, DataFrames.DataFrame(k = ["cd", "ef"], z = [true, false]); by = :k)
    @test r.k == ["ab", "cd", "ef"] && isequal(r.z, [missing, true, false])
    @test isequal(r.y, [1, 2, missing])
    # a joined table goes back out as a Tables.jl table
    @test DataFrames.nrow(DataFrames.DataFrame(inner_join(df, t; by = :k))) == 1
    io = IOBuffer(); Arrow.write(io, left_join(df, t; by = :k)); seekstart(io)
    @test isequal(Table(Arrow.Table(io)).w, [1.5, missing])
end

@testset "compat: combining tables" begin
    csv = Table(CSV.File(IOBuffer("k,v\nab,1\ncd,2\n")))
    df = DataFrames.DataFrame(k = ["ef", "ab"], v = [3, 1])
    # text of any string type is one column of String
    r = bind_rows(csv, df; id = :src)
    @test r isa Table && r.k == ["ab", "cd", "ef", "ab"] && eltype(r.k) == String
    @test r.v == [1, 2, 3, 1] && r.src == ["1", "1", "2", "2"]
    a = IOBuffer(); Arrow.write(a, Table(; k = ["gh"], w = [1.5])); seekstart(a)
    ta = Table(Arrow.Table(a))
    r = bind_rows(df, ta, csv)
    @test r.k == ["ef", "ab", "gh", "ab", "cd"] && eltype(r.k) == String
    @test isequal(r.w, [missing, missing, 1.5, missing, missing])
    @test eltype(r.w) == Union{Missing,Float64} && eltype(r.v) == Union{Missing,Int}
    @test bind_rows([(a = 1,)], [(a = 2.5,)]).a == [1.0, 2.5]
    r = bind_cols(df, Table(CSV.File(IOBuffer("w\n1.5\n2.5\n"))))
    @test names(r) == [:k, :v, :w] && r.w == [1.5, 2.5] && r.k === df.k
    # set operations on foreign tables as the second table
    @test union(csv, df).k == ["ab", "cd", "ef"]
    @test intersect(csv, df).k == ["ab"] && setdiff(csv, df).k == ["cd"]
    @test union(csv, df) isa Table && eltype(union(csv, df).k) == String
    # a combined table goes back out as a Tables.jl table
    d = DataFrames.DataFrame(bind_rows(csv, df))
    @test d.k == ["ab", "cd", "ef", "ab"] && d.v == [1, 2, 3, 1]
    io = IOBuffer(); Arrow.write(io, bind_rows(df, ta)); seekstart(io)
    @test isequal(Table(Arrow.Table(io)).w, [missing, missing, 1.5])
    z = Table(; a = Int[], b = String[])
    io = IOBuffer(); Arrow.write(io, bind_rows(z, z)); seekstart(io)
    zt = Table(Arrow.Table(io))
    @test names(zt) == [:a, :b] && nrow(zt) == 0 && eltype(zt.a) == Int
end

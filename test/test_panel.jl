using Test, TableOps, StableRNGs
import Dates
import Tables
isdefined(@__MODULE__, :same_table) || include("checks.jl")
isdefined(@__MODULE__, :gf) || (gf(x, f) = getfield(x, f))
isdefined(@__MODULE__, :um) || (um(T) = Union{Missing,T})
pt(p) = getfield(p, :table)
ser(p) = getfield(p, :series)
dt = (store = ["B", "A", "A", "B"], date = [2, 3, 1, 1], x = [20.0, 30.0, 10.0, 5.0])

@testset "PanelTable construction" begin
    p = PanelTable(dt; id = :store, time = :date)
    @test p isa PanelTable && p isa TableOps.AbstractTable
    t = pt(p)
    @test t isa Table && names(t) == [:store, :date, :x]
    @test t.store == ["A", "A", "B", "B"] && t.date == [1, 3, 1, 2]
    @test t.x == [10.0, 30.0, 5.0, 20.0]
    @test gf(p, :id) == [:store] && gf(p, :time) == :date
    @test ser(p).codes == [1, 1, 2, 2] && ser(p).perm == [1, 2, 3, 4]
    @test ser(p).starts == [1, 3, 5] && ser(p).ngroups == 2
    @test dt.store == ["B", "A", "A", "B"] && dt.date == [2, 3, 1, 1]  # input unchanged
    check_concrete_eltypes(p)                                           # gather path
    @test pt(p).store !== dt.store                                      # sorted: a copy
    # already sorted: columns are shared
    ds = (store = ["A", "A", "B"], date = [1, 2, 1], x = [1.0, 2.0, 3.0])
    ps = PanelTable(ds; id = :store, time = :date)
    @test all(i -> getfield(pt(ps), :columns)[i] === ds[i], 1:3)
    @test ser(ps).codes == [1, 1, 2]
    # id as a vector, strings, several ids
    d2 = (a = [2, 1, 1, 2], b = ["y", "x", "x", "x"], t = [1, 2, 1, 1], v = 1:4)
    p2 = PanelTable(d2; id = [:a, :b], time = :t)
    @test pt(p2).a == [1, 1, 2, 2] && pt(p2).b == ["x", "x", "x", "y"]
    @test pt(p2).t == [1, 2, 1, 1] && pt(p2).v == [3, 2, 4, 1]
    @test gf(p2, :id) == [:a, :b] && nseries(p2) == 3
    @test gf(PanelTable(d2; id = ["a", "b"], time = "t"), :id) == [:a, :b]
    # zero id columns: one series, sorted by time
    p0 = PanelTable((t = [3, 1, 2], x = [30, 10, 20]); time = :t)
    @test pt(p0).t == [1, 2, 3] && pt(p0).x == [10, 20, 30]
    @test gf(p0, :id) == Symbol[] && nseries(p0) == 1 && ser(p0).starts == [1, 4]
    # no rows, one row
    pe = PanelTable((s = String[], t = Int[]); id = :s, time = :t)
    @test nseries(pe) == 0 && ser(pe).starts == [1] && nrow(pt(pe)) == 0
    @test nseries(PanelTable((t = Int[],); time = :t)) == 0
    p1 = PanelTable((s = ["a"], t = [5]); id = :s, time = :t)
    @test nseries(p1) == 1 && ser(p1).codes == [1]
    # a panel from any Tables.jl source
    rows = [(s = "b", t = 2, x = 1), (s = "a", t = 1, x = 2)]
    pr = PanelTable(rows; id = :s, time = :t)
    @test pt(pr).s == ["a", "b"] && pt(pr).x == [2, 1]
    @test pt(PanelTable(Table(; s = ["b", "a"], t = [2, 1]); id = :s, time = :t)).s ==
        ["a", "b"]
    # a column named table, id, time or series is fine
    pn = PanelTable((id = ["a", "a"], time = [2, 1], table = [1, 2]); id = :id,
        time = :time)
    @test pt(pn).table == [2, 1] && pt(pn).time == [1, 2]
    # Unicode and spaced names
    du = (var"組" = ["b", "a"], var"date x" = [1, 1], v = [1, 2])
    pu = PanelTable(du; id = :組, time = Symbol("date x"))
    @test pt(pu).組 == ["a", "b"] && gf(pu, :time) == Symbol("date x")
end

@testset "PanelTable time and id types" begin
    P(d; kw...) = PanelTable(d; kw...)
    pf = P((s = ["a", "a", "a"], t = [0.5, -0.0, 1.5]); id = :s, time = :t)
    @test pt(pf).t[2:3] == [0.5, 1.5] && eltype(pt(pf).t) == Float64
    # -0.0 and 0.0 are one time
    @test msg(() -> P((s = ["a", "a"], t = [0.0, -0.0]); id = :s, time = :t)) ==
        "PanelTable: an (id, time) pair is not unique. Got s = \"a\", t = -0.0 in rows " *
        "1 and 2. Give each pair one row: drop the repeats, or combine them first, " *
        "for example with group_by and summarize."
    d = Dates.Date(2020, 1, 31)
    pd = P((t = [d + Dates.Day(1), d], v = [1, 2]); time = :t)
    @test pt(pd).t == [d, d + Dates.Day(1)] && eltype(pt(pd).t) == Dates.Date
    pdt = P((t = [Dates.DateTime(2020, 1, 2), Dates.DateTime(2020, 1, 1)],); time = :t)
    @test pt(pdt).t[1] == Dates.DateTime(2020, 1, 1)
    pr = P((t = [3//2, 1//2],); time = :t)
    @test pt(pr).t == [1//2, 3//2]
    # a nullable column without missing keeps its type
    pm = P((t = um(Int)[2, 1], s = um(String)["a", "a"]); id = :s, time = :t)
    @test eltype(pt(pm).t) == um(Int) && eltype(pt(pm).s) == um(String)
    # NaN and Inf
    @test pt(P((s = [NaN, 1.0, NaN], t = [2, 1, 1]); id = :s, time = :t)).t == [1, 1, 2]
    # -0.0 and 0.0 in an id column are one series
    pz = P((s = [0.0, -0.0, 0.0], t = [1, 2, 3]); id = :s, time = :t)
    @test nseries(pz) == 1 && ser(pz).codes == [1, 1, 1]
    @test isequal(pt(P((s = [NaN, 1.0, NaN], t = [2, 1, 1]); id = :s, time = :t)).s,
        [1.0, NaN, NaN])
    pinf = P((t = [Inf, 1.0],); time = :t)
    @test pt(pinf).t == [1.0, Inf]
    # unsigned and small integers
    @test pt(P((t = UInt8[200, 3],); time = :t)).t == UInt8[3, 200]
    @test pt(P((t = Int8[5, -5],); time = :t)).t == Int8[-5, 5]
    # not a time
    for (col, T) in ((["a", "b"], "String"), ([true, false], "Bool"), ([:a, :b], "Symbol"),
                     (['a', 'b'], "Char"), ([1 + 2im, 2 + 1im], "Complex{Int64}"),
                     (Any[1, 2], "Any"), ([missing, missing], "Missing"))
        @test msg(() -> P((t = col,); time = :t)) ==
            "PanelTable: the time column does not hold times. Got t with element type " *
            "$T. Use numbers or dates (Int, Float64, Date, DateTime); parse text into " *
            "dates first."
    end
    @test msg(() -> P((t = [1, missing, 3],); time = :t)) ==
        "PanelTable: the time column holds a value that is not a time. Got t is missing " *
        "in row 2. Drop or fix that row first, for example where(t, :t => " *
        "each(!ismissing))."
    @test msg(() -> P((t = [1.0, NaN],); time = :t)) ==
        "PanelTable: the time column holds a value that is not a time. Got t is NaN " *
        "in row 2. Drop or fix that row first, for example where(t, :t => " *
        "each(!isnan))."
    # ids
    @test msg(() -> P((s = ["a", missing], t = [1, 2]); id = :s, time = :t)) ==
        "PanelTable: an id column holds missing. Got s is missing in row 2. A series " *
        "with no id would merge unrelated rows; drop those rows first, for example " *
        "where(t, :s => each(!ismissing)), or give them an id, for example " *
        "mutate(t, s = :s => each(x -> coalesce(x, \"unknown\")))."
    @test msg(() -> P((s = [1 + 0im, 2], t = [1, 2]); id = :s, time = :t)) ==
        "PanelTable: an id column has no order. Got s with element type Complex{Int64}. " *
        "Id columns are sorted, so isless must compare their values; give the column " *
        "one element type first."
    for (col, t) in (([missing, missing], [1, 2]), (Missing[], Int[]))
        @test msg(() -> P((s = col, t = t); id = :s, time = :t)) ==
            "PanelTable: an id column holds only missing. Got s with element type " *
            "Missing. A series with no id would merge unrelated rows; drop those rows " *
            "first, for example where(t, :s => each(!ismissing)), or give them an id, " *
            "for example mutate(t, s = :s => each(x -> coalesce(x, \"unknown\")))."
    end
    @test msg(() -> P((s = Any[], t = Int[]); id = :s, time = :t)) ==
        "PanelTable: an id column has no order. Got s with element type Any. " *
        "Id columns are sorted, so isless must compare their values; give the column " *
        "one element type first."
    @test msg(() -> P((s = Any["a", 1], t = [1, 2]); id = :s, time = :t)) ==
        "PanelTable: an id column has no order. Got s with element type Any. " *
        "Id columns are sorted, so isless must compare their values; give the column " *
        "one element type first."
end

@testset "PanelTable construction errors" begin
    d = (s = ["a", "b", "a"], t = [1, 1, 1], x = [1, 2, 3])
    @test msg(() -> PanelTable(d; id = :s, time = :t)) ==
        "PanelTable: an (id, time) pair is not unique. Got s = \"a\", t = 1 in rows 1 " *
        "and 3. Give each pair one row: drop the repeats, or combine them first, for " *
        "example with group_by and summarize."
    @test msg(() -> PanelTable((t = [2, 1, 2],); time = :t)) ==
        "PanelTable: an (id, time) pair is not unique. Got t = 2 in rows 1 and 3. " *
        "Give each pair one row: drop the repeats, or combine them first, for " *
        "example with group_by and summarize."
    # several repeats: the first in sorted order is named
    @test msg(() -> PanelTable((s = ["b", "b", "a", "a"], t = [1, 1, 1, 1]); id = :s,
        time = :t)) ==
        "PanelTable: an (id, time) pair is not unique. Got s = \"a\", t = 1 in rows 3 " *
        "and 4. Give each pair one row: drop the repeats, or combine them first, for " *
        "example with group_by and summarize."
    @test msg(() -> PanelTable(d; id = :s)) ==
        "PanelTable: time is required. Got no time. Write PanelTable(t; id = :store, " *
        "time = :date)."
    @test msg(() -> PanelTable(d; id = :zz, time = :t)) ==
        "PanelTable: column not found. Got :zz. Available columns: :s, :t, :x."
    @test msg(() -> PanelTable(dt; id = :store, time = :dat)) ==
        "PanelTable: column not found. Got :dat. Did you mean :date?"
    @test msg(() -> PanelTable(d; id = :t, time = :t)) ==
        "PanelTable: a column cannot be both id and time. Got :t. Choose another time " *
        "column, or take it out of id."
    @test msg(() -> PanelTable(d; id = [:s, :s], time = :t)) ==
        "PanelTable: an id column is named twice. Got :s. Name each id column once."
    @test msg(() -> PanelTable(d; id = 1, time = :t)) ==
        "PanelTable: id must be a column name or a vector of names. Got 1. Write " *
        "id = :store or id = [:store, :region]; leave it out for one series."
    @test msg(() -> PanelTable(d; id = [:s, 2], time = :t)) ==
        "PanelTable: id must be a column name or a vector of names. Got Any[:s, 2]. " *
        "Write id = :store or id = [:store, :region]; leave it out for one series."
    @test msg(() -> PanelTable(d; id = :s, time = 3)) ==
        "PanelTable: time must be one column name. Got 3. Write time = :date."
    @test msg(() -> PanelTable(d; id = :s, time = [:t])) ==
        "PanelTable: time must be one column name. Got [:t]. Write time = :date."
    @test msg(() -> PanelTable(3; time = :t)) ==
        "PanelTable: input is not a Tables.jl table. Got Int64. Pass a NamedTuple of " *
        "vectors, a vector of NamedTuples or another Tables.jl table; collect a " *
        "generator first: Table(collect(x))."
    @test_throws MethodError PanelTable(d, :s, :t)
    @test msg(() -> PanelTable(Table(); time = :t)) ==
        "PanelTable: column not found. Got :t. The table has no columns."
end

@testset "PanelTable accessors" begin
    p = PanelTable(dt; id = :store, time = :date)
    @test panel_id(p) == [:store] && panel_time(p) == :date && nseries(p) == 2
    panel_id(p)[1] = :zz                       # a copy
    @test gf(p, :id) == [:store]
    s = series_ids(p)
    @test s isa Table && names(s) == [:store] && s.store == ["A", "B"]
    p2 = PanelTable((a = [2, 1, 1, 2], b = ["y", "x", "x", "x"], t = [1, 2, 1, 1]);
        id = [:a, :b], time = :t)
    s2 = series_ids(p2)
    @test names(s2) == [:a, :b] && s2.a == [1, 2, 2] && s2.b == ["x", "x", "y"]
    @test eltype(s2.a) == Int && eltype(s2.b) == String
    s0 = series_ids(PanelTable((t = [1, 2],); time = :t))
    @test s0 isa Table && names(s0) == Symbol[] && nrow(s0) == 0
    @test nrow(series_ids(PanelTable((s = String[], t = Int[]); id = :s, time = :t))) == 0
    for f in (panel_id, panel_time, nseries, series_ids)
        @test msg(() -> f(Table(; a = [1]))) ==
            "$(nameof(f)): needs a PanelTable. Got Table. Make one with " *
            "PanelTable(t; id = :store, time = :date)."
    end
    @test @inferred(nseries(p)) == 2
    @test @inferred(panel_time(p)) == :date
    @test @inferred(panel_id(p)) == [:store]
    @test @inferred(TableOps._increasing([1, 1, 2], [1, 2, 1]))
    @test !TableOps._increasing([1, 1, 2], [1, 1, 1])
    @test !TableOps._increasing([2, 1], [1, 2])
    # the constructor's inner functions, on concrete columns
    t = Table(; store = ["B", "A", "A", "B"], date = [2, 3, 1, 1])
    @inferred TableOps._sortpanel(t, [:store], :date)
    @inferred TableOps._nodups(t, [:store], :date, [1, 2, 3, 4], [2, 1, 1, 2],
        [2, 3, 1, 1])
    @inferred series_ids(p)
end

@testset "PanelTable construction against a reference" begin
    rng = StableRNG(71)
    n = 400
    sid = [string("s", Base.rand(rng, 1:9)) for _ in 1:n]
    tm = Base.rand(rng, 1:5000, n)
    keep = unique(i -> (sid[i], tm[i]), 1:n)        # unique pairs
    d = (s = sid[keep], t = tm[keep], x = Base.rand(rng, length(keep)))
    p = PanelTable(d; id = :s, time = :t)
    ref = sortperm(collect(zip(d.s, d.t)))           # a plain sort of the pairs
    @test pt(p).s == d.s[ref] && pt(p).t == d.t[ref] && pt(p).x == d.x[ref]
    codes = [findfirst(==(s), sort(unique(d.s))) for s in pt(p).s]
    @test ser(p).codes == codes && ser(p).perm == 1:length(keep)
    @test diff(ser(p).starts) == [count(==(k), codes) for k in 1:ser(p).ngroups]
    # the same table sorted already: no copy
    p2 = PanelTable(pt(p); id = :s, time = :t)
    @test all(i -> getfield(pt(p2), :columns)[i] === getfield(pt(p), :columns)[i], 1:3)
    # a duplicate pair is found whatever the order of the rows
    j = Base.rand(rng, 1:length(keep))
    dd = (s = [d.s; d.s[j]], t = [d.t; d.t[j]], x = [d.x; 0.0])
    @test occursin("an (id, time) pair is not unique", msg(() ->
        PanelTable(dd; id = :s, time = :t)))
end

@testset "Dates is not a dependency" begin
    @test !isdefined(TableOps, :Dates)
    proj = read(joinpath(pkgdir(TableOps), "Project.toml"), String)
    @test !occursin("Dates", first(split(proj, "[compat]")))
    @test occursin("Dates = \"1\"", proj)
end

@testset "PanelTable as a table" begin
    p = PanelTable(dt; id = :store, time = :date)
    @test nrow(p) == 4 && ncol(p) == 3 && names(p) == [:store, :date, :x]
    @test p.store == ["A", "A", "B", "B"] && p.x == [10.0, 30.0, 5.0, 20.0]
    @test p.store === pt(p).store
    @test propertynames(p) == (:store, :date, :x)
    @test_throws ArgumentError p.zzz
    @test msg(() -> p.zzz) == "getproperty: column not found. Got :zzz. Available " *
        "columns: :store, :date, :x."
    @test msg(() -> (p.x = [1.0])) == "setproperty!: a PanelTable cannot be changed in " *
        "place. Got :x. Use mutate to get a new panel with the changed column."
    pc = PanelTable((id = ["a"], time = [1], table = [3], series = [4]); id = :id,
        time = :time)
    @test pc.id == ["a"] && pc.time == [1] && pc.table == [3] && pc.series == [4]
    # as_table drops the panel
    @test as_table(p) === pt(p) && as_table(p) isa Table
    @test nrow(as_table(PanelTable((t = Int[],); time = :t))) == 0
    # the Tables.jl interface
    @test Tables.istable(p) && Tables.columnaccess(p)
    @test Tables.columnnames(p) == [:store, :date, :x]
    @test Tables.getcolumn(p, :x) === p.x && Tables.getcolumn(p, 2) === p.date
    @test Tables.schema(p).names == (:store, :date, :x)
    @test Tables.schema(p).types == (String, Int, Float64)
    @test Table(p) isa Table && Table(p).store === p.store
    @test Tables.rowtable(p)[1] == (store = "A", date = 1, x = 10.0)
    @test Tables.columntable(p).date == [1, 3, 1, 2]
    # a panel is a table for the constructor too
    @test PanelTable(p; id = :store, time = :date) == p
    # other keys: the rows are sorted again
    pk = PanelTable(p; id = :x, time = :date)
    @test pk.x == [5.0, 10.0, 20.0, 30.0] && pk.store == ["B", "A", "B", "A"] &&
        pk.date == [1, 1, 2, 3] && gf(pk, :id) == [:x] && nseries(pk) == 4
    pk = PanelTable(p; id = :store, time = :x)
    @test pk.store == ["A", "A", "B", "B"] && pk.x == [10.0, 30.0, 5.0, 20.0] &&
        pk.date == [1, 3, 1, 2] && gf(pk, :time) == :x
    pg = PanelTable(group_by(p, :x); id = :date, time = :x)
    @test pg isa PanelTable && gf(pg, :id) == [:date] && pg.date == [1, 1, 2, 3] &&
        pg.x == [5.0, 10.0, 20.0, 30.0] && pg.store == ["B", "A", "B", "A"] &&
        nseries(pg) == 3
    # copy is independent, same panel
    c = copy(p)
    @test c == p && isequal(c, p) && hash(c) == hash(p) && c !== p
    @test c.x !== p.x && gf(c, :id) !== gf(p, :id)
    c.x[1] = -1.0
    @test p.x[1] == 10.0
    @test ser(c).codes !== ser(p).codes && ser(c).codes == ser(p).codes
    # equality: same data, id and time
    q = PanelTable(dt; id = :store, time = :date)
    @test q == p && isequal(q, p) && hash(q) == hash(p)
    @test p != PanelTable(dt; id = :store, time = :x)
    @test p != PanelTable(dt; time = :x) && !isequal(p, PanelTable(dt; time = :x))
    @test p != pt(p) && !isequal(p, pt(p))
    m = PanelTable((t = [1, 2], v = [1, missing]); time = :t)
    @test ismissing(m == m) && isequal(m, m)
    @test ismissing(m == copy(m))
    @test same_table(p, q) && !same_table(p, pt(p)) && !same_table(pt(p), p)
    @test !same_table(p, PanelTable(dt; time = :x))
end

@testset "PanelTable printing" begin
    p = PanelTable(dt; id = :store, time = :date)
    io = IOBuffer()
    show(IOContext(io, :displaysize => (24, 80)), MIME("text/plain"), p)
    @test String(take!(io)) == join([
        "PanelTable: 2 series by store, time date",
        "4×3 Table",
        " store    date        x",
        " String  Int64  Float64",
        " ──────────────────────",
        " A           1     10.0",
        " A           3     30.0",
        " B           1      5.0",
        " B           2     20.0"], "\n")
    @test sprint(show, p) == "PanelTable: 2 series by store, time date"
    @test sprint(show, PanelTable((t = [1],); time = :t)) ==
        "PanelTable: 1 series, time t"
    @test sprint(show, PanelTable((t = Int[],); time = :t)) ==
        "PanelTable: 0 series, time t"
    p2 = PanelTable((a = [1], b = ["x"], t = [1]); id = [:a, :b], time = :t)
    @test sprint(show, p2) == "PanelTable: 1 series by a, b, time t"
    @test sprint(show, PanelTable((var"my id" = [1], var"my t" = [1]);
        id = Symbol("my id"), time = Symbol("my t"))) ==
        "PanelTable: 1 series by my id, time my t"
    @test sprint(glimpse, p) == """
        PanelTable: 2 series by store, time date
        4×3 Table
         store  String   A, A, B, B
         date   Int64    1, 3, 1, 2
         x      Float64  10.0, 30.0, 5.0, 20.0
        """
    @test sprint(glimpse, PanelTable((t = Int[],); time = :t)) ==
        "PanelTable: 0 series, time t\n0×1 Table\n t  Int64\n"
    # a header cut to a narrow display
    narrow = IOContext(IOBuffer(), :displaysize => (24, 20), :limit => true)
    show(narrow, MIME("text/plain"), p)
    @test startswith(String(take!(narrow.io)), "PanelTable: 2 serie…\n")
end

dp = (store = ["B", "A", "A", "B"], date = [2, 3, 1, 1], x = [20.0, 30.0, 10.0, 5.0],
      y = ["a", "b", "c", "d"])
pp = PanelTable(dp; id = :store, time = :date)

@testset "panel select, rename, relocate, pull" begin
    r = check_forms_agree(select, pp, :store, :date, :y)
    @test r isa PanelTable && names(r) == [:store, :date, :y]
    @test gf(r, :id) == [:store] && gf(r, :time) == :date && ser(r) === ser(pp)
    @test r.y === pp.y                                      # columns are shared
    @test names(select(pp, :date, :store)) == [:date, :store]
    @test names(select(pp, everything())) == names(pp)
    @test names(select(pp, except(:y))) == [:store, :date, :x]
    r = select(pp, :store, :date; z = :x)
    @test names(r) == [:store, :date, :z] && r.z === pp.x && gf(r, :id) == [:store]
    # an id or time column that is only renamed follows its name
    r = select(pp, :date, :x; sid = :store)
    @test names(r) == [:date, :x, :sid] && gf(r, :id) == [:sid] && gf(r, :time) == :date
    r = select(pp, :store; when = :date)
    @test gf(r, :time) == :when && gf(r, :id) == [:store]
    r = select(pp, :store, :date, :x; sid = :store)         # picked too: the id stays
    @test gf(r, :id) == [:store] && names(r) == [:store, :date, :x, :sid]
    @test msg(() -> select(pp, :date, :x)) ==
        "select: an id column of the panel would be removed. Got :store. Keep it " *
        "among the picks, or call as_table first."
    @test msg(() -> select(pp, :store, :x)) ==
        "select: the time column of the panel would be removed. Got :date. Keep it " *
        "among the picks, or call as_table first."
    @test msg(() -> select(pp, :nope)) == "select: column not found. Got :nope. " *
        "Available columns: :store, :date, :x, :y."
    @test msg(() -> select(pp)) == "select: no columns picked. Got an empty selection. " *
        "Name at least one column, or use everything() for all of them."
    # rename updates the panel
    r = check_forms_agree(rename, pp; sid = :store)
    @test r isa PanelTable && names(r) == [:sid, :date, :x, :y]
    @test gf(r, :id) == [:sid] && gf(r, :time) == :date && ser(r) === ser(pp)
    r = rename(pp; when = :date, v = :x)
    @test gf(r, :time) == :when && gf(r, :id) == [:store] &&
        names(r) == [:store, :when, :v, :y]
    r = rename(pp; store = :date, date = :store)           # a swap: the roles move
    @test gf(r, :id) == [:date] && gf(r, :time) == :store &&
        names(r) == [:date, :store, :x, :y]
    @test msg(() -> rename(pp; x = :nope)) == "rename: column not found. Got :nope. " *
        "Available columns: :store, :date, :x, :y."
    @test msg(() -> rename(pp; date = :x)) == "rename: two columns would have the same " *
        "name. Got :date. Rename the other one too, or drop it first with select."
    # relocate and pull
    r = check_forms_agree(relocate, pp, :x)
    @test r isa PanelTable && names(r) == [:x, :store, :date, :y] && ser(r) === ser(pp)
    @test gf(r, :id) == [:store] && gf(r, :time) == :date
    @test names(relocate(pp, :store; after = :y)) == [:date, :x, :y, :store]
    @test pull(pp, :x) === pp.x && pull(pp, "y") === pp.y
    @test (pp |> pull(:x)) === pp.x && pull(:x)(pp) === pp.x
    @test msg(() -> pull(pp, :nope)) == "pull: column not found. Got :nope. Available " *
        "columns: :store, :date, :x, :y."
    # inputs are not changed, element types stay concrete
    check_panel_unchanged(p -> select(p, :store, :date, :x), pp)
    check_panel_unchanged(p -> rename(p; sid = :store), pp)
    check_panel_unchanged(p -> relocate(p, :x), pp)
    check_concrete_eltypes(select(pp, :store, :date, :x))
    # one series, no rows, Unicode and spaced names
    p0 = PanelTable((t = [2, 1], x = [1, 2]); time = :t)
    @test names(select(p0, :t)) == [:t] && gf(select(p0, :t), :id) == Symbol[]
    @test msg(() -> select(p0, :x)) == "select: the time column of the panel would be " *
        "removed. Got :t. Keep it among the picks, or call as_table first."
    pe = PanelTable((s = String[], t = Int[], x = Float64[]); id = :s, time = :t)
    @test names(select(pe, :s, :t)) == [:s, :t] && nseries(select(pe, :s, :t)) == 0
    pu = PanelTable((var"組" = ["b", "a"], var"date x" = [1, 1], v = [1, 2]);
        id = :組, time = Symbol("date x"))
    r = rename(pu; var"new 組" = :組)
    @test gf(r, :id) == [Symbol("new 組")] &&
        names(r) == [Symbol("new 組"), Symbol("date x"), :v]
    r = select(pu, :組, Symbol("date x"))
    @test gf(r, :time) == Symbol("date x") && gf(r, :id) == [:組]
    r = select(pu, :組; when = Symbol("date x"))
    @test gf(r, :time) == :when && names(r) == [:組, :when]
    r = rename(pu; var"new date" = Symbol("date x"))
    @test gf(r, :time) == Symbol("new date") && gf(r, :id) == [:組]
    pt2 = PanelTable((s = ["a", "a"], var"時 間" = [2, 1], v = [1, 2]); id = :s,
        time = Symbol("時 間"))
    @test gf(select(pt2, :s, Symbol("時 間")), :time) == Symbol("時 間")
    @test gf(rename(pt2; t = Symbol("時 間")), :time) == :t
    @test gf(select(pt2, :s; 時 = Symbol("時 間")), :time) == :時
    @test msg(() -> select(pt2, :s, :v)) == "select: the time column of the panel " *
        "would be removed. Got Symbol(\"時 間\"). Keep it among the picks, or call " *
        "as_table first."
end

@testset "group_by on a panel" begin
    g = group_by(pp, :store)
    @test g isa GroupedTable{PanelTable} && getfield(g, :parent) === pp
    @test getfield(g, :keys) == [:store]
    # grouping by the id is the series index
    ix = getfield(g, :index)
    @test ix.codes == ser(pp).codes && ix.perm == ser(pp).perm &&
        ix.starts == ser(pp).starts
    @test ungroup(g) === pp && as_table(g) === pt(pp) && as_table(g) isa Table
    @test (pp |> group_by(:store)) isa GroupedTable{PanelTable}
    r = check_forms_agree(group_by, pp, :y)
    @test r isa GroupedTable{PanelTable} && getfield(r, :keys) == [:y]
    check_panel_unchanged(p -> group_by(p, :y), pp)
    u = ungroup(group_by(pp, :y))
    @test u == pp && same_table(u, pp) && ser(u) === ser(pp)
    @test group_by(pp, :y; sort = false) isa GroupedTable{PanelTable}
    g2 = group_by(pp, :y)
    @test getfield(g2, :index).ngroups == 4
    @test getfield(group_by(g2, :store), :index).ngroups == 2    # replaces the grouping
    # groups may mix series: group by a column, not the id
    d = (s = ["a", "a", "b", "b"], r = ["x", "x", "x", "y"], t = [1, 2, 1, 2])
    pr = PanelTable(d; id = :s, time = :t)
    gr = group_by(pr, :r)
    @test getfield(gr, :index).codes == [1, 1, 1, 2] && getfield(gr, :index).ngroups == 2
    # time can be a group column
    gt = group_by(pr, :t)
    @test getfield(gt, :index).codes == [1, 2, 1, 2]
    @test msg(() -> group_by(pp, :nope)) == "group_by: column not found. Got :nope. " *
        "Available columns: :store, :date, :x, :y."
    @test msg(() -> group_by(pp)) == "group_by: no columns picked. Got an empty " *
        "selection. Name at least one column, for example group_by(t, :a); to " *
        "summarize the whole table leave out group_by."
    # table interface of a grouped panel
    @test nrow(g) == 4 && ncol(g) == 4 && names(g) == names(pp)
    @test g.x === pp.x && propertynames(g) == propertynames(pp)
    @test Tables.istable(g) && Tables.columnnames(g) == [:store, :date, :x, :y]
    @test Table(g).store === pp.store
    c = copy(g)
    @test c == g && isequal(c, g) && hash(c) == hash(g) && c !== g
    @test getfield(c, :parent) !== pp && getfield(c, :parent) == pp
    @test g != group_by(pp, :y) && g != pp && !same_table(g, pp) &&
        same_table(g, group_by(pp, :store))
    @test sprint(show, g) == "GroupedTable: 2 groups by store"
    io = IOBuffer()
    show(IOContext(io, :displaysize => (24, 80)), MIME("text/plain"), g)
    @test startswith(String(take!(io)),
        "GroupedTable: 2 groups by store\nPanelTable: 2 series by store, time date\n4×4 " *
        "Table\n")
    @test startswith(sprint(glimpse, g),
        "GroupedTable: 2 groups by store\nPanelTable: 2 series by store, time date\n4×4 " *
        "Table\n")
    @test panel_id(g) == [:store] && panel_time(g) == :date && nseries(g) == 2
    @test series_ids(g).store == ["A", "B"]
    # select, rename, relocate, pull keep panel and groups
    r = select(g, :store, :date, :x)
    @test r isa GroupedTable{PanelTable} && getfield(r, :parent) isa PanelTable
    @test names(r) == [:store, :date, :x] && getfield(r, :keys) == [:store]
    @test getfield(r, :index) === getfield(g, :index)
    r = select(g, :date, :x; sid = :store)                     # the key follows
    @test getfield(r, :keys) == [:sid] && gf(getfield(r, :parent), :id) == [:sid]
    @test msg(() -> select(g, :store, :x)) == "select: the time column of the panel " *
        "would be removed. Got :date. Keep it among the picks, or call as_table first."
    @test msg(() -> select(g2, :date, :x, :store)) == "select: a group column would " *
        "be removed. Got :y. Keep it among the picks, or call ungroup first."
    r = rename(g; sid = :store)
    @test getfield(r, :keys) == [:sid] && gf(getfield(r, :parent), :id) == [:sid]
    @test getfield(r, :parent) isa PanelTable
    r = relocate(g, :x)
    @test names(r) == [:x, :store, :date, :y] && getfield(r, :parent) isa PanelTable
    @test pull(g, :x) === pp.x
    check_grouped_input_unchanged(x -> select(x, :store, :date), g)
end
dm = (store = ["A", "A", "A", "B", "B"], date = [1, 2, 3, 1, 2],
      x = [1.0, 2.0, 4.0, 10.0, 20.0], reg = ["n", "n", "n", "n", "s"])
pm = PanelTable(dm; id = :store, time = :date)

@testset "series of a row subset" begin
    t = Table(; s = ["a", "a", "b", "b", "b"], t = [1, 2, 1, 2, 3])
    @test TableOps._series(t, [:s]) isa TableOps.GroupIndex
    ix = TableOps._series(t, [:s])
    @test ix.codes == [1, 1, 2, 2, 2] && ix.starts == [1, 3, 6] && ix.ngroups == 2
    @test TableOps._series(t, Symbol[]).codes == [1, 1, 1, 1, 1]
    @test TableOps._series(Table(; s = String[]), [:s]).ngroups == 0
    @test TableOps._series(Table(; s = String[]), Symbol[]).ngroups == 0
    t2 = Table(; a = [1, 1, 1, 2], b = [0.0, -0.0, NaN, NaN])
    @test TableOps._series(t2, [:a, :b]).codes == [1, 1, 2, 3]       # -0.0 is 0.0
    t3 = Table(; a = [1, 1, 2], b = ["x", "y", "y"])
    @test TableOps._series(t3, [:a, :b]).codes == [1, 2, 3]
    @test @inferred(TableOps._series(t, [:s])) isa TableOps.GroupIndex
    # _take keeps the panel order and recomputes the series
    r = TableOps._take(pm, [2, 3, 5])
    @test r isa PanelTable && r.store == ["A", "A", "B"] && ser(r).codes == [1, 1, 2]
    @test TableOps._take(pm, Int[]) isa PanelTable && nseries(TableOps._take(pm, 1:0)) == 0
end

@testset "mutate runs per series" begin
    r = check_forms_agree(mutate, pm; prev = :x => lag, cs = :x => cumsum)
    @test r isa PanelTable && names(r) == [:store, :date, :x, :reg, :prev, :cs]
    @test isequal(r.prev, [missing, 1.0, 2.0, missing, 10.0])
    @test r.cs == [1.0, 3.0, 7.0, 10.0, 30.0] && eltype(r.cs) == Float64
    @test ser(r) === ser(pm) && gf(r, :id) == [:store] && gf(r, :time) == :date
    @test r.store === pm.store && r.x === pm.x                      # shared columns
    # a plain table crosses the series, the panel does not
    @test as_table(pm) |> mutate(cs = :x => cumsum) |> pull(:cs) ==
        [1.0, 3.0, 7.0, 17.0, 37.0]
    @test mutate(pm; m = :x => (x -> x .- first(x))).m == [0.0, 1.0, 3.0, 0.0, 10.0]
    @test mutate(pm; n = t -> fill(nrow(t), nrow(t))).n == [3, 3, 3, 2, 2]
    @test mutate(pm; k = 5).k == [5, 5, 5, 5, 5]
    @test mutate(pm; k = :x => length).k == [3, 3, 3, 2, 2]
    @test mutate(pm; v = [7]).v == fill(7, 5)
    @test mutate(pm; b = :x => (x -> sum(x) / length(x))).b ==
        [7 / 3, 7 / 3, 7 / 3, 15.0, 15.0]
    # later specs see earlier ones; a column is replaced
    r = mutate(pm; a = :x => cumsum, b = :a => lag, x = :x => (x -> x .* 2))
    @test names(r) == [:store, :date, :x, :reg, :a, :b] && r.x == 2 .* pm.x
    @test isequal(r.b, [missing, 1.0, 3.0, missing, 10.0])
    # across leaves out the id and time columns
    r = mutate(pm, across(of_type(Real), cumsum))
    @test names(r) == [:store, :date, :x, :reg, :x_cumsum] &&
        r.x_cumsum == [1.0, 3.0, 7.0, 10.0, 30.0]
    r = mutate(pm, across(everything(), (; f = identity)))
    @test names(r) == [:store, :date, :x, :reg, :x_f, :reg_f]
    r = mutate(pm, across([:date, :x], lag))                         # named picks are kept
    @test names(r) == [:store, :date, :x, :reg, :date_lag, :x_lag]
    @test isequal(r.date_lag, [missing, 1, 2, missing, 1])
    # the id and time columns cannot be changed
    for (n, v) in ((:store, "z"), (:date, 1))
        e = "mutate: an id or time column of a panel cannot be changed. Got :$n. " *
            "Changing it could move rows between series or out of time order; call " *
            "as_table first."
        @test msg(() -> mutate(pm; (n => v,)...)) == e
        @test msg(() -> mutate(pm; z = 1, (n => v,)...)) == e
        @test msg(() -> mutate(pm, across(n, identity; names = "{col}"))) == e
        @test msg(() -> mutate(group_by(pm, :reg); (n => v,)...)) == e
        @test msg(() -> mutate(group_by(pm, :reg), across(n, identity; names = "{col}"))) ==
            e
    end
    # a group column is protected as in any grouped table
    @test msg(() -> mutate(group_by(pm, :reg); reg = "z")) == "mutate: a group column " *
        "cannot be changed. Got :reg. Changing it would move rows between groups; call " *
        "ungroup first, and group_by again afterwards."
    @test msg(() -> mutate(pm; v = [1, 2])) == "mutate: a column has the wrong length. " *
        "Got v has 2 rows, the group store = \"A\" has 3. Return a single value " *
        "(repeated for every row) or exactly 3 values."
    # one series with no id columns
    p0 = PanelTable((t = [3, 1, 2], x = [30, 10, 20]); time = :t)
    @test isequal(mutate(p0; p = :x => lag).p, [missing, 10, 20])
    # no rows
    pe = PanelTable((s = String[], t = Int[], x = Float64[]); id = :s, time = :t)
    r = mutate(pe; y = :x => cumsum, z = 1)
    @test r isa PanelTable && nrow(r) == 0 && names(r) == [:s, :t, :x, :y, :z]
    @test eltype(r.y) == Float64 && nseries(r) == 0
    @test msg(() -> mutate(pe; s = "a")) == "mutate: an id or time column of a panel " *
        "cannot be changed. Got :s. Changing it could move rows between series or out " *
        "of time order; call as_table first."
    @test names(mutate(pe, across(of_type(Real), cumsum))) == [:s, :t, :x, :x_cumsum]
    # one row, missing and NaN values, Unicode names
    p1 = PanelTable((s = ["a"], t = [1], x = [missing]); id = :s, time = :t)
    @test isequal(mutate(p1; y = :x => lag).y, [missing])
    pn = PanelTable((s = ["a", "a"], t = [1, 2], x = [NaN, 1.0]); id = :s, time = :t)
    @test isequal(mutate(pn; y = :x => lag).y, [missing, NaN])
    pu = PanelTable((var"組" = ["b", "a", "a"], t = [1, 2, 1], var"my x" = [1, 2, 3]);
        id = :組, time = :t)
    @test isequal(mutate(pu; var"d x" = :var"my x" => lag).var"d x", [missing, 3, missing])
    # inputs unchanged, concrete types
    check_panel_unchanged(p -> mutate(p; prev = :x => lag), pm)
    check_concrete_eltypes(mutate(pm; prev = :x => lag, c = :x => cumsum))
    @test @inferred(TableOps._mutate(pm, TableOps.ColSpec[])) isa PanelTable
end

mean_(x) = sum(x) / length(x)

@testset "where runs per series" begin
    r = check_forms_agree(where, pm, :x => (x -> x .>= maximum(x)))
    @test r isa PanelTable && r.store == ["A", "B"] && r.date == [3, 2] &&
        r.x == [4.0, 20.0]
    @test ser(r).codes == [1, 2] && ser(r).starts == [1, 2, 3]
    @test as_table(pm) |> where(:x => (x -> x .>= maximum(x))) |> pull(:date) == [2]
    r = where(pm, :x => each(>(1.5)), :reg => each(==("n")))
    @test r.date == [2, 3, 1] && r.store == ["A", "A", "B"] && ser(r).codes == [1, 1, 2]
    r = where(pm, :store => each(==("B")))                     # a series disappears
    @test ser(r).codes == [1, 1] && ser(r).ngroups == 1 && nseries(r) == 1
    @test series_ids(r).store == ["B"]
    r = where(pm, :x => each(>(100)))
    @test r isa PanelTable && nrow(r) == 0 && nseries(r) == 0 && ser(r).starts == [1]
    @test where(pm) === pm && where(pm, t -> trues(nrow(t))) == pm
    @test where(pm, t -> t.x .> 1.5).date == [2, 3, 1, 2]
    @test msg(() -> where(pm, :x => each(x -> 1))) == "where: a condition must give " *
        "true, false or missing. Got condition 1 gave 1 of type Int64 in row 1 of group " *
        "store = \"A\". Return Bool values, for example :x => each(>(1))."
    @test msg(() -> where(pm, :nope => each(>(1)))) == "where: column not found. Got " *
        ":nope. Available columns: :store, :date, :x, :reg."
    pe = PanelTable((s = String[], t = Int[], x = Float64[]); id = :s, time = :t)
    @test where(pe, :x => each(>(1))) isa PanelTable &&
        nrow(where(pe, :x => each(>(1)))) == 0
    p1 = PanelTable((s = ["a"], t = [1], x = [2.0]); id = :s, time = :t)
    @test nrow(where(p1, :x => each(>(1)))) == 1 && nrow(where(p1, :x => each(>(5)))) == 0
    check_panel_unchanged(p -> where(p, :x => each(>(1.5))), pm)
    check_concrete_eltypes(where(pm, :x => each(>(1.5))))
    # a grouped panel: per group, the panel is kept
    g = group_by(pm, :reg)
    r = where(g, :x => (x -> x .>= mean_(x)))
    @test r isa GroupedTable{PanelTable} && getfield(r, :parent) isa PanelTable
    @test getfield(r, :parent).x == [10.0, 20.0] && getfield(r, :keys) == [:reg]
    @test ser(getfield(r, :parent)).codes == [1, 1] && getfield(r, :index).codes == [1, 2]
end

@testset "windows over groups that mix series" begin
    g = group_by(pm, :reg)                                      # reg n holds A and B
    e = "mutate: a window function runs over a group that mixes series. Got group " *
        "reg = \"n\" holds the series store = \"A\" and store = \"B\". A lag, lead or " *
        "rolling window " *
        "must not cross series. Group by the id columns as well, group_by(p, :reg, " *
        ":store), or summarize to the new level first, or call as_table first."
    @test msg(() -> mutate(g; prev = :x => lag)) == e
    @test msg(() -> mutate(g; r = :x => lead)) == e
    @test msg(() -> mutate(g, across(:x, lag))) == e
    @test msg(() -> mutate(g, across(:x, (a = sum, b = lag)))) == e
    @test msg(() -> mutate(g; z = 1, prev = :x => lag)) == e
    @test msg(() -> where(g, :x => lag)) == replace(e, "mutate:" => "where:")
    @test msg(() -> mutate(group_by(pm, :date); prev = :x => lag)) ==
        "mutate: a window function runs over a group that mixes series. Got group " *
        "date = 1 holds the series store = \"A\" and store = \"B\". A lag, lead or " *
        "rolling window must " *
        "not cross series. Group by the id columns as well, group_by(p, :date, :store), " *
        "or summarize to the new level first, or call as_table first."
    # ranks use the values only: a cross-sectional rank runs
    r = mutate(group_by(pm, :date); r = :x => min_rank)
    @test r.r == [1, 1, 1, 2, 2] && r isa GroupedTable{PanelTable}
    @test mutate(group_by(pm, :date); r = :x => row_number).r == [1, 1, 1, 2, 2]
    @test mutate(group_by(pm, :date); r = :x => percent_rank).r == [0.0, 0.0, 0.0, 1.0, 1.0]
    @test mutate(g; r = :x => dense_rank).r == [1, 2, 3, 4, 1]
    @test mutate(g, across(:x, min_rank)).x_min_rank == [1, 2, 3, 4, 1]
    @test where(group_by(pm, :date), t -> min_rank(t.x) .== 1).x == [1.0, 2.0, 4.0]
    # other functions, and groups inside a series, are fine
    @test mutate(g; s = :x => sum).s == [17.0, 17.0, 17.0, 17.0, 20.0]
    @test mutate(g; c = :x => cumsum).c == [1.0, 3.0, 7.0, 17.0, 20.0]
    r = mutate(group_by(pm, :store); prev = :x => lag)
    @test isequal(r.prev, [missing, 1.0, 2.0, missing, 10.0])
    r = mutate(group_by(pm, :reg, :store); prev = :x => lag)
    @test isequal(r.prev, [missing, 1.0, 2.0, missing, missing])
    r = mutate(group_by(pm, :store, :reg); prev = :x => lag)
    @test isequal(r.prev, [missing, 1.0, 2.0, missing, missing]) &&
        r isa GroupedTable{PanelTable}
    # a user's own function is not seen: it runs (documented)
    @test mutate(g; prev = :x => (x -> lag(x))).prev isa Vector
    # one series (no id): groups never mix
    p0 = PanelTable((t = [1, 2, 3], r = ["a", "a", "b"], x = [1, 2, 3]); time = :t)
    @test isequal(mutate(group_by(p0, :r); p = :x => lag).p, [missing, 1, missing])
    @test isequal(mutate(group_by(p0, :t); p = :x => lag).p, [missing, missing, missing])
    # a group that has the id as key and no rows
    pe = PanelTable((s = String[], r = String[], t = Int[], x = Float64[]); id = :s,
        time = :t)
    @test nrow(mutate(group_by(pe, :r); prev = :x => lag)) == 0
    @test TableOps._mixed(TableOps.GroupIndex([1, 1, 2], 2), [1, 1, 2]) == (0, 0, 0)
    @test TableOps._mixed(TableOps.GroupIndex([1, 1, 1], 1), [1, 2, 2]) == (1, 1, 2)
    @test TableOps._mixed(TableOps.GroupIndex([2, 1, 2], 2), [3, 1, 4]) == (2, 3, 4)
end
@testset "arrange is refused" begin
    e = "arrange: a panel is always sorted by id, then time. Got arrange on a " *
        "PanelTable. Sort a plain table instead: as_table(p) |> arrange(...)."
    @test msg(() -> arrange(pm, :x)) == e
    @test msg(() -> arrange(pm, desc(:x))) == e
    @test msg(() -> (pm |> arrange(:x))) == e
    @test msg(() -> arrange(pm, :x; by_group = true)) == e
    @test msg(() -> arrange(group_by(pm, :reg), :x)) == e
    @test msg(() -> arrange(group_by(pm, :reg), :x; by_group = true)) == e
    @test as_table(pm) |> arrange(desc(:x)) |> pull(:x) == [20.0, 10.0, 4.0, 2.0, 1.0]
end

@testset "slice verbs keep the panel order" begin
    r = check_forms_agree(slice, pm, 2:3)
    @test r isa PanelTable && r.store == ["A", "A"] && r.date == [2, 3] &&
        ser(r).codes == [1, 1]
    r = slice(pm, [5, 1, 4])                         # panel order, not the order given
    @test r.store == ["A", "B", "B"] && r.date == [1, 1, 2] && ser(r).codes == [1, 2, 2]
    @test slice(pm, 4).x == [10.0] && nrow(slice(pm, Int[])) == 0 &&
        slice(pm, Int[]) isa PanelTable
    @test msg(() -> slice(pm, [1, 3, 1])) == "slice: the result would hold an (id, " *
        "time) pair twice. Got store = \"A\", date = 1 in row 1. A panel has one row for " *
        "each pair: pick each row once, or call as_table first."
    @test msg(() -> slice(pm, 9)) == "slice: row number out of range. Got 9. The table " *
        "has 5 rows, numbered 1 to 5."
    r = check_forms_agree(slice_head, pm; n = 2)
    @test r isa PanelTable && r.date == [1, 2] && ser(r).codes == [1, 1]
    @test nrow(slice_head(pm; n = 0)) == 0 && nrow(slice_head(pm; n = 99)) == 5
    r = check_forms_agree(slice_tail, pm; n = 2)
    @test r.store == ["B", "B"] && r.date == [1, 2] && ser(r).codes == [1, 1]
    @test nrow(slice_tail(pm; n = 0)) == 0 && slice_tail(pm; n = 99) == pm
    r = check_forms_agree(slice_min, pm, :x; n = 2)
    @test r.x == [1.0, 2.0] && ser(r).ngroups == 1
    r = check_forms_agree(slice_max, pm, :x; n = 2)             # ranked: 20, 10
    @test r.x == [10.0, 20.0] && r.store == ["B", "B"] && r.date == [1, 2]
    @test slice_max(pm, :x; n = 1).x == [20.0] &&
        slice_min(pm, :x; n = 1, with_ties = false).x == [1.0]
    r = slice_sample(pm; n = 3, rng = StableRNG(1))
    plain = as_table(pm) |> slice_sample(n = 3, rng = StableRNG(1))
    @test r isa PanelTable && sort(r.x) == sort(plain.x) && r.x == sort(plain.x)[sortperm(
        [findfirst(==(v), pm.x) for v in sort(plain.x)])]
    @test sort([findfirst(==(v), pm.x) for v in r.x]) ==
        [findfirst(==(v), pm.x) for v in r.x]
    @test slice_sample(pm; n = 1, rng = StableRNG(2), replace = true) isa PanelTable
    e = msg(() -> slice_sample(pm; n = 20, rng = StableRNG(1), replace = true))
    @test startswith(e,
        "slice_sample: the result would hold an (id, time) pair twice. Got ")
    @test msg(() -> slice_sample(pm; n = 9, rng = StableRNG(1))) == "slice_sample: n is " *
        "larger than the number of rows. Got n = 9 with 5 rows. Use n = 5 or less, or " *
        "replace = true to sample with replacement."
    @test nrow(slice_sample(pm; n = 5, rng = StableRNG(1))) == 5
    # all rows: the panel again
    @test slice_sample(pm; n = 5, rng = StableRNG(1)) == pm
    pe = PanelTable((s = String[], t = Int[], x = Float64[]); id = :s, time = :t)
    @test slice_head(pe; n = 2) isa PanelTable && nrow(slice_tail(pe; n = 2)) == 0
    @test nrow(slice_min(pe, :x; n = 0)) == 0 &&
        nrow(slice_sample(pe; n = 0, rng = StableRNG(1))) == 0
    @test msg(() -> slice_sample(pe; n = 1, rng = StableRNG(1))) ==
        "slice_sample: cannot " *
        "sample from a table with no rows. Got n = 1 with 0 rows. Use n = 0."
    check_panel_unchanged(p -> slice(p, [4, 1]), pm)
    check_panel_unchanged(p -> slice_min(p, :x; n = 2), pm)
    check_concrete_eltypes(slice_max(pm, :x; n = 2))
    # per group, and the rows stay in panel order
    g = group_by(pm, :reg)
    r = slice_head(g; n = 1)
    @test r isa GroupedTable{PanelTable} && getfield(r, :parent).x == [1.0, 20.0]
    @test getfield(r, :parent).store == ["A", "B"] && getfield(r, :index).codes == [1, 2]
    r = slice_max(g, :x; n = 1)
    @test getfield(r, :parent).x == [10.0, 20.0]
    @test slice_min(g, :x; n = 2).x == [1.0, 2.0, 20.0]
    @test slice(g, 1).x == [1.0, 20.0] && slice_tail(g; n = 1) isa GroupedTable{PanelTable}
    @test msg(() -> slice(g, 2)) == "slice: row number out of range. Got 2 in group " *
        "reg = \"s\". The group has 1 row, numbered 1 to 1."
    # group order is not panel order
    gd = group_by(pm, :date)
    r = slice_tail(gd; n = 1)
    @test getfield(r, :parent).store == ["A", "B", "B"] &&
        getfield(r, :parent).date == [3, 1, 2]
    @test getfield(r, :index).codes == [3, 1, 2] &&
        ser(getfield(r, :parent)).codes == [1, 2, 2]
    @test msg(() -> slice(group_by(pm, :store), [1, 1])) ==
        "slice: the result would hold " *
        "an (id, time) pair twice. Got store = \"A\", date = 1 in row 1. A panel has one " *
        "row for each pair: pick each row once, or call as_table first."
    @test startswith(msg(() -> slice_sample(group_by(pm, :store); n = 9, rng = StableRNG(1),
        replace = true)), "slice_sample: the result would hold an (id, time) pair twice")
    @test msg(() -> slice_sample(group_by(pm, :store); n = 4, rng = StableRNG(1))) ==
        "slice_sample: n is larger than the number of rows. Got n = 4 with 3 rows in " *
        "group store = \"A\". Use a smaller n, or replace = true to sample with " *
            "replacement."
    r = slice_sample(group_by(pm, :store); n = 2, rng = StableRNG(5))
    @test nrow(r) == 4 && getfield(r, :parent) isa PanelTable
    check_grouped_input_unchanged(x -> slice_head(x; n = 1), g)
end

@testset "distinct on a panel" begin
    r = check_forms_agree(distinct, pm, :store, :date)
    @test r isa PanelTable && names(r) == [:store, :date] && nrow(r) == 5
    @test names(distinct(pm, :date, :store, :x)) == [:date, :store, :x]
    @test gf(distinct(pm, :date, :store), :id) == [:store] &&
        ser(distinct(pm, :date, :store)).codes == ser(pm).codes
    @test distinct(pm) == pm && distinct(pm; keep_all = true) == pm
    p3 = PanelTable((s = ["a", "a", "b"], t = [1, 2, 1], x = [5, 5, 6]); id = :s, time = :t)
    r = check_forms_agree(distinct, p3, :x; keep_all = true)
    @test r isa PanelTable && r.s == ["a", "b"] && r.t == [1, 1] && ser(r).codes == [1, 2]
    @test msg(() -> distinct(pm, :x)) == "distinct: an id column of the panel would be " *
        "removed. Got :store. Pick it too, write keep_all = true, or call as_table first."
    @test msg(() -> distinct(pm, :store, :x)) == "distinct: the time column of the panel " *
        "would be removed. Got :date. Pick it too, write keep_all = true, or call " *
            "as_table first."
    @test msg(() -> distinct(pm, :nope)) == "distinct: column not found. Got :nope. " *
        "Available columns: :store, :date, :x, :reg."
    g = group_by(p3, :s)
    r = distinct(g, :x; keep_all = true)
    @test r isa GroupedTable{PanelTable} && getfield(r, :parent).x == [5, 6]
    r = distinct(g, :s, :t)
    @test getfield(r, :parent) isa PanelTable && names(r) == [:s, :t]
    @test msg(() -> distinct(g, :x)) == "distinct: the time column of the panel would " *
        "be removed. Got :t. Pick it too, write keep_all = true, or call as_table first."
    r = distinct(group_by(p3, :x), :s, :t; keep_all = true)    # groups that mix series
    @test getfield(r, :parent) == p3
    pe = PanelTable((s = String[], t = Int[]); id = :s, time = :t)
    @test distinct(pe) isa PanelTable && nrow(distinct(pe, :s, :t)) == 0
    check_panel_unchanged(p -> distinct(p, :store, :date), pm)
end

@testset "row verbs against a reference" begin
    rng = StableRNG(5)
    n = 120
    d = (s = [string("s", Base.rand(rng, 1:6)) for _ in 1:n], t = Base.rand(rng, 1:40, n),
         x = Base.rand(rng, n))
    keep = unique(i -> (d.s[i], d.t[i]), 1:n)
    d = (s = d.s[keep], t = d.t[keep], x = d.x[keep])
    p = PanelTable(d; id = :s, time = :t)
    N = nrow(p)
    for _ in 1:20
        rows = unique(Base.rand(rng, 1:N, Base.rand(rng, 0:N)))
        r = slice(p, rows)
        @test r.x == p.x[sort(rows)] && r.s == p.s[sort(rows)]
        @test ser(r).codes == TableOps._series(pt(r), [:s]).codes
        @test ser(r).ngroups == length(unique(r.s))
    end
    sel = p.x .> 0.5
    r = where(p, :x => each(>(0.5)))
    @test r.x == p.x[sel] && ser(r).codes == TableOps._series(pt(r), [:s]).codes
    @test slice_max(p, :x; n = 7).x == p.x[sort(sortperm(p.x; rev = true)[1:7])]
    # the series index is the one a new panel would have
    @test ser(r).starts == ser(PanelTable(pt(r); id = :s, time = :t)).starts
end
@testset "summarize on a panel" begin
    r = check_forms_agree(summarize, pm; total = :x => sum)         # per time point
    @test r isa PanelTable && names(r) == [:date, :total]
    @test r.date == [1, 2, 3] && r.total == [11.0, 22.0, 4.0]
    @test gf(r, :id) == Symbol[] && gf(r, :time) == :date && nseries(r) == 1
    @test ser(r).starts == [1, 4]
    r = summarize(group_by(pm, :store); total = :x => sum, n = :x => length)
    @test names(r) == [:store, :date, :total, :n] && r.store == pm.store && r.total == pm.x
    @test gf(r, :id) == [:store] && ser(r).codes == ser(pm).codes && r.n == fill(1, 5)
    r = summarize(group_by(pm, :reg); total = :x => sum)            # a new level
    @test names(r) == [:reg, :date, :total] && gf(r, :id) == [:reg]
    @test r.reg == ["n", "n", "n", "s"] && r.date == [1, 2, 3, 2]
    @test r.total == [11.0, 2.0, 4.0, 20.0] && ser(r).codes == [1, 1, 1, 2] &&
        nseries(r) == 2
    r = summarize(group_by(pm, :date); n = :x => length)            # time as the group
    @test names(r) == [:date, :n] && gf(r, :id) == Symbol[] && r.n == [2, 2, 1]
    r = summarize(group_by(pm, :date, :reg); n = :x => length)      # id first, then time
    @test names(r) == [:reg, :date, :n] && gf(r, :id) == [:reg] && gf(r, :time) == :date
    @test r.reg == ["n", "n", "n", "s"] && r.date == [1, 2, 3, 2] && r.n == [2, 1, 1, 1]
    r = summarize(pm, across(of_type(Real), sum))                   # time is not picked
    @test names(r) == [:date, :x_sum] && r.x_sum == [11.0, 22.0, 4.0]
    @test summarize(pm; k = t -> nrow(t)).k == [2, 2, 1]
    @test summarize(pm; c = 1).c == [1, 1, 1]
    @test eltype(summarize(pm; m = :x => (x -> sum(x) > 5 ? 1.0 : missing)).m) ==
        um(Float64)
    @test msg(() -> summarize(pm; date = :x => sum)) == "summarize: a result column has " *
        "the name of the time column of the panel. Got :date. Give the result another " *
        "name, for example total = ..., or call as_table first."
    @test msg(() -> summarize(group_by(pm, :reg); reg = :x => sum)) == "summarize: a " *
        "result column has the name of a group column. Got :reg. Give the result " *
        "another name, for example total = ..., or call ungroup first."
    @test msg(() -> summarize(pm)) == "summarize: no summaries. Got no specifications. " *
        "Write name = :col => f, for example summarize(t; total = :x => sum)."
    @test msg(() -> summarize(pm; z = :nope => sum)) == "summarize: column not found. " *
        "Got :nope. Available columns: :store, :date, :x, :reg."
    @test msg(() -> summarize(pm; z = :x)) ==
        "summarize: a result must be a single value " *
        "per group. Got z gave a vector of 2 values in group date = 1. Reduce it, for " *
        "example with sum or first, or use mutate to keep one value per row."
    # a missing group value cannot become an id
    pr = PanelTable((s = ["a", "b"], r = um(String)["x", missing], t = [1, 1]); id = :s,
        time = :t)
    @test msg(() -> summarize(group_by(pr, :r); n = :t => length)) ==
        "summarize: a group " *
        "column holds missing, a panel id cannot. Got r is missing in group number 2. " *
            "Drop " *
        "those rows first, for example where(p, :r => each(!ismissing)), or call " *
            "as_table first."
    @test summarize(where(pr, :r => each(!ismissing)), n = :t => length) isa PanelTable
    # no rows, one row, dates, missing values
    pe = PanelTable((s = String[], t = Int[], x = Float64[]); id = :s, time = :t)
    r = summarize(pe; n = :x => length)
    @test r isa PanelTable && nrow(r) == 0 && names(r) == [:t, :n] && nseries(r) == 0
    @test nrow(summarize(group_by(pe, :s); n = :x => length)) == 0
    p1 = PanelTable((s = ["a"], t = [1], x = [2.0]); id = :s, time = :t)
    @test summarize(p1; m = :x => sum).m == [2.0]
    d = Dates.Date(2020, 1, 1)
    pdt = PanelTable((s = ["a", "b", "a"], t = [d, d, d + Dates.Day(1)], x = [1, 2, 3]);
        id = :s, time = :t)
    r = summarize(pdt; m = :x => sum)
    @test r.t == [d, d + Dates.Day(1)] && r.m == [3, 3] && eltype(r.t) == Dates.Date
    pm2 = PanelTable((s = ["a", "a"], t = [1, 2], x = [1, missing]); id = :s, time = :t)
    @test isequal(summarize(pm2; m = :x => sum).m, [1, missing])
    pu = PanelTable((var"組" = ["b", "a"], t = [1, 1], var"my x" = [1, 2]); id = :組,
        time = :t)
    r = summarize(group_by(pu, :組); var"s x" = :var"my x" => sum)
    @test names(r) == [:組, :t, Symbol("s x")] && r.組 == ["a", "b"]
    check_panel_unchanged(p -> summarize(p; total = :x => sum), pm)
    check_concrete_eltypes(summarize(group_by(pm, :reg); total = :x => sum))
    # against a reference loop
    rng = StableRNG(9)
    n = 300
    dd = (s = [string("s", Base.rand(rng, 1:5)) for _ in 1:n], t = Base.rand(rng, 1:30, n),
          x = Base.rand(rng, 1:100, n), g = [Base.rand(rng, ["u", "v"]) for _ in 1:n])
    keep = unique(i -> (dd.s[i], dd.t[i]), 1:n)
    dd = map(c -> c[keep], dd)
    p = PanelTable(dd; id = :s, time = :t)
    r = summarize(p; m = :x => sum)
    ref = Dict{Int,Int}()
    for i in eachindex(dd.t)
        ref[dd.t[i]] = get(ref, dd.t[i], 0) + dd.x[i]
    end
    @test r.t == sort(collect(keys(ref))) && r.m == [ref[t] for t in r.t]
    r = summarize(group_by(p, :g); m = :x => sum, k = :x => length)
    ref = Dict{Tuple{String,Int},Int}()
    for i in eachindex(dd.t)
        ref[(dd.g[i], dd.t[i])] = get(ref, (dd.g[i], dd.t[i]), 0) + dd.x[i]
    end
    @test [(r.g[i], r.t[i]) for i in 1:nrow(r)] == sort(collect(keys(ref)))
    @test r.m == [ref[(r.g[i], r.t[i])] for i in 1:nrow(r)] && sum(r.k) == nrow(p)
    @test ser(r).codes == [r.g[i] == "u" ? 1 : 2 for i in 1:nrow(r)]
end

@testset "tally on a panel" begin
    r = check_forms_agree(tally, pm)
    @test r isa Table && r.n == [5]
    r = tally(pm, :reg)
    @test r isa Table && r.reg == ["n", "s"] && r.n == [4, 1]
    r = tally(group_by(pm, :store))
    @test r isa Table && r.store == ["A", "B"] && r.n == [3, 2]
    r = tally(group_by(pm, :store), :reg; name = :k)
    @test r.store == ["A", "B", "B"] && r.reg == ["n", "n", "s"] && r.k == [3, 1, 1]
    @test tally(pm; name = :count).count == [5]
    @test tally(pm, :store, :date) isa Table && nrow(tally(pm, :store, :date)) == 5
    @test msg(() -> tally(pm, :nope)) == "tally: column not found. Got :nope. Available " *
        "columns: :store, :date, :x, :reg."
    @test msg(() -> tally(group_by(pm, :store); name = :store)) == "tally: the count " *
        "column has the name of a group column. Got :store. Choose another name, for " *
        "example name = :count."
    pe = PanelTable((s = String[], t = Int[]); id = :s, time = :t)
    @test tally(pe).n == [0]
    @test nrow(tally(pe, :s)) == 0
    check_panel_unchanged(p -> tally(p, :reg), pm)
end
@testset "the macros on a panel" begin
    y = @check_macro(mutate(pm; prev = :x => lag), @mutate(pm, prev = lag(x)))
    @test y isa PanelTable && isequal(y.prev, [missing, 1.0, 2.0, missing, 10.0])
    y = @check_macro(mutate(pm; z = :x => cumsum, w = :z => lag),
        @mutate(pm, z = cumsum(x), w = lag(z)))
    @test isequal(y.w, [missing, 1.0, 3.0, missing, 10.0])
    @check_macro(where(pm, :x => (x -> x .>= maximum(x))), @where(pm, x >= maximum(x)))
    @check_macro(where(pm, :x => each(>(1.5)), :reg => each(==("n"))),
        @where(pm, x > 1.5, reg == "n"))
    @check_macro(select(pm, :store, :date; y = :x), @select(pm, store, date; y = x))
    @check_macro(select(pm, :store, :date), @select(pm, store, date))
    @check_macro(select(pm, :store, :date, :x), @select(pm, -reg))
    @check_macro(rename(pm; sid = :store), @rename(pm, sid = store))
    @check_macro(relocate(pm, :x), @relocate(pm, x))
    @check_macro(distinct(pm, :store, :date), @distinct(pm, store, date))
    @check_macro(slice_head(pm; n = 2), @slice_head(pm; n = 2))
    @check_macro(slice_min(pm, :x; n = 2), @slice_min(pm, x; n = 2))
    @check_macro(slice(pm, 2:3), @slice(pm, 2:3))
    @test @pull(pm, x) === pm.x
    g = @check_macro(group_by(pm, :reg), @group_by(pm, reg))
    @test g isa GroupedTable{PanelTable}
    @test (g |> @ungroup()) === pm
    gy = @check_macro(group_by(pp, :x), @group_by(pp, x))
    @test ungroup(gy) == pp && same_table(ungroup(gy), pp)
    check_panel_unchanged(p -> @group_by(p, x), pp)
    @check_macro(summarize(pm; total = :x => sum), @summarize(pm, total = sum(x)))
    @check_macro(summarize(g; total = :x => sum), @summarize(g, total = sum(x)))
    @check_macro(tally(pm, :reg), @tally(pm, reg))
    r = @summarize(pm, across(of_type(Real), sum))
    @test names(r) == [:date, :x_sum]
    r = @mutate(pm, across(of_type(Real), cumsum))
    @test names(r) == [:store, :date, :x, :reg, :x_cumsum]
    x_sum = 7
    @test msg(() -> @summarize(pm, across(x, sum), k = x_sum)) == "@summarize: a " *
        "specification reads a name that across makes. Got x_sum. Specifications are " *
        "independent, so a bare name cannot read what across makes. Write \$x_sum for " *
        "the variable x_sum, or compute the value again."
    @test @summarize(pm, across(x, sum), k = $x_sum).k == [7, 7, 7]
    # a PanelTable call is the table of @where
    r = @where(PanelTable(dm; id = :store, time = :date), x > 1)
    @test r isa PanelTable && nrow(r) == 4
    # the window check reads the calls of an expression
    g = group_by(pm, :reg)
    e = "mutate: a window function runs over a group that mixes series. Got group " *
        "reg = \"n\" holds the series store = \"A\" and store = \"B\". A lag, lead or " *
        "rolling window " *
        "must not cross series. Group by the id columns as well, group_by(p, :reg, " *
        ":store), or summarize to the new level first, or call as_table first."
    @test msg(() -> @mutate(g, prev = lag(x))) == e
    @test msg(() -> @mutate(g, z = x - lag(x))) == e
    @test msg(() -> (g |> @mutate(z = lead(x)))) == e
    @test msg(() -> @where(g, lag(x) > 1)) == replace(e, "mutate:" => "where:")
    @test msg(() -> @mutate(g, across(x, lag))) == e
    @test @mutate(g, s = sum(x)).s == [17.0, 17.0, 17.0, 17.0, 20.0]
    @test @mutate(g, c = cumsum(x)).c == [1.0, 3.0, 7.0, 17.0, 20.0]
    @test isequal(@mutate(group_by(pm, :store), prev = lag(x)).prev,
        [missing, 1.0, 2.0, missing, 10.0])
    @test isequal(@mutate(pm, prev = lag(x), lead = lead(x)).lead, [2.0, 4.0, missing, 20.0,
        missing])
    # a rank over mixed series groups is cross-sectional
    y = @check_macro(mutate(group_by(pm, :date); r = :x => min_rank),
        @mutate(group_by(pm, :date), r = min_rank(x)))
    @test y.r == [1, 1, 1, 2, 2] && y isa GroupedTable{PanelTable}
    @test (group_by(pm, :date) |> @mutate(r = row_number(x))).r == [1, 1, 1, 2, 2]
    @test @mutate(g, r = min_rank(x), s = x / sum(x)).r == [1, 2, 3, 4, 1]
    @test msg(() -> @arrange(pm, x)) == "arrange: a panel is always sorted by id, then " *
        "time. Got arrange on a PanelTable. Sort a plain table instead: as_table(p) |> " *
        "arrange(...)."
    @test msg(() -> @mutate(pm, store = "z")) ==
        "mutate: an id or time column of a panel " *
        "cannot be changed. Got :store. Changing it could move rows between series or " *
        "out of time order; call as_table first."
end

@testset "summarize checks windows like mutate" begin
    g = group_by(pm, :reg)
    e = "summarize: a window function runs over a group that mixes series. Got group " *
        "reg = \"n\", date = 1 holds the series store = \"A\" and store = \"B\". " *
        "A lag, lead or rolling window must not cross series. Group by the id columns as " *
        "well, " *
        "group_by(p, :reg, :store), or call as_table first."
    @test msg(() -> summarize(g; d = :x => lag)) == e
    @test msg(() -> summarize(g; d = :x => lead)) == e
    @test msg(() -> summarize(g, across(:x, lag))) == e
    @test msg(() -> @summarize(g, d = sum(x - lag(x; default = 0.0)))) == e
    eu = "summarize: a window function runs over a group that mixes series. Got group " *
         "date = 1 holds the series store = \"A\" and store = \"B\". A lag, lead or " *
         "rolling window must " *
         "not cross series. Group by the id columns as well, group_by(p, :store), or " *
         "call as_table first."
    @test msg(() -> @summarize(pm, d = sum(x - lag(x; default = 0.0)))) == eu
    @test msg(() -> summarize(pm; d = :x => lag)) == eu
    # the id among the keys: a group is one series
    r = @summarize(group_by(pm, :store), d = sum(x - lag(x; default = 0.0)))
    @test r isa PanelTable && r.d == pm.x
    # one series: never mixed
    p0 = PanelTable((t = [1, 2, 3], x = [1.0, 2.0, 3.0]); time = :t)
    @test @summarize(p0, d = sum(lag(x; default = 0.0))).d == [0.0, 0.0, 0.0]
    # a function of the user's that is not marked still runs
    @test summarize(g; d = :x => (x -> sum(lag(x; default = 0.0)))) isa PanelTable
end

@testset "an interpolated function takes part in the window check" begin
    g = group_by(pm, :reg)
    e = "mutate: a window function runs over a group that mixes series. Got group " *
        "reg = \"n\" holds the series store = \"A\" and store = \"B\". A lag, lead or " *
        "rolling window " *
        "must not cross series. Group by the id columns as well, group_by(p, :reg, " *
        ":store), or summarize to the new level first, or call as_table first."
    f = lag
    @test msg(() -> @mutate(g, y = $f(x))) == e
    @test msg(() -> @mutate(g, y = x - $f(x))) == e
    @test msg(() -> @where(g, $f(x) > 1)) == replace(e, "mutate:" => "where:")
    @test msg(() -> @summarize(g, y = sum($f(x)))) ==
        "summarize: a window function runs over a group that mixes series. Got group " *
        "reg = \"n\", date = 1 holds the series store = \"A\" and store = \"B\". " *
        "A lag, lead or rolling window must not cross series. Group by the id columns as " *
        "well, " *
        "group_by(p, :reg, :store), or call as_table first."
    f = lead
    @test msg(() -> @mutate(g, y = $f(x))) == e
    f = min_rank
    @test @mutate(g, y = $f(x)).y == [1, 2, 3, 4, 1]
    @test @where(g, $f(x) == 1) isa GroupedTable{PanelTable}
    @test @summarize(g, y = sum($f(x))).y isa Vector
    f = lag
    @test isequal(@mutate(group_by(pm, :store), y = $f(x)).y,
        [missing, 1.0, 2.0, missing, 10.0])
    @test isequal(@mutate(pm, y = $f(x)).y, [missing, 1.0, 2.0, missing, 10.0])
end

@testset "panel messages that name a fix that works" begin
    # a result named like the time column
    @test msg(() -> summarize(pm; date = :x => sum)) == "summarize: a result column has " *
        "the name of the time column of the panel. Got :date. Give the result another " *
        "name, for example total = ..., or call as_table first."
    @test msg(() -> summarize(group_by(pm, :date); date = :x => sum)) ==
        "summarize: a result column has the name of the time column of the panel. Got " *
        ":date. Give the result another name, for example total = ..., or call " *
        "as_table first."
    @test msg(() -> summarize(pm, across(:x, sum; names = "date"))) ==
        "summarize: a result column has the name of the time column of the panel. Got " *
        ":date. Give the result another name, for example total = ..., or call " *
        "as_table first."
    # a group key with no order: sort = false is ignored by a panel summarize
    po = PanelTable((s = ["a", "b"], o = Any[1, "x"], t = [1, 1]); id = :s, time = :t)
    @test msg(() -> summarize(group_by(po, :o; sort = false); n = :t => length)) ==
        "summarize: a group key has no order. Got o with element type Any. A summarize " *
        "of a panel sorts its groups by key, so give the column one element type first, " *
        "or call as_table first."
    # no rows: across over an id or time column gives the panel message
    p0 = PanelTable((s = String[], t = Int[], x = Float64[]); id = :s, time = :t)
    for (c, d) in (([:x, :t], [:x, :date]), ([:x, :s], [:x, :store]))
        @test msg(() -> mutate(p0, across(c, identity; names = "{col}"))) ==
            "mutate: an id or time column of a panel cannot be changed. Got :$(c[2]). " *
            "Changing it could move rows between series or out of time order; call " *
            "as_table first."
        @test msg(() -> mutate(pm, across(d, identity; names = "{col}"))) ==
            "mutate: an id or time column of a panel cannot be changed. Got :$(d[2]). " *
            "Changing it could move rows between series or out of time order; call " *
            "as_table first."
    end
    @test msg(() -> mutate(p0, across(:x, identity; names = "{col}"))) === nothing
    # the suggested id for a missing one fits the column
    @test msg(() -> PanelTable((s = [1, missing], t = [1, 2]); id = :s, time = :t)) ==
        "PanelTable: an id column holds missing. Got s is missing in row 2. A series " *
        "with no id would merge unrelated rows; drop those rows first, for example " *
        "where(t, :s => each(!ismissing)), or give them an id, for example " *
        "mutate(t, s = :s => each(x -> coalesce(x, 0)))."
    @test msg(() -> PanelTable((s = ["a", missing], t = [1, 2]); id = :s, time = :t)) ==
        "PanelTable: an id column holds missing. Got s is missing in row 2. A series " *
        "with no id would merge unrelated rows; drop those rows first, for example " *
        "where(t, :s => each(!ismissing)), or give them an id, for example " *
        "mutate(t, s = :s => each(x -> coalesce(x, \"unknown\")))."
    # a panel with no id: the group label is not empty
    p1 = PanelTable((t = [1, 2, 3], x = [1, 2, 3]); time = :t)
    @test msg(() -> mutate(p1, y = :x => (x -> [1, 2]))) ==
        "mutate: a column has the wrong length. Got y has 2 rows, the group (one " *
        "series) has 3. Return a single value (repeated for every row) or exactly 3 " *
        "values."
end

isdefined(@__MODULE__, :prevflag) || (prevflag(x) = [missing; x[1:end-1]])
TableOps.window_function(::typeof(prevflag)) = true

@testset "windows through a pipe and in a single-call where" begin
    p = PanelTable((store = ["A", "A", "B", "B"], reg = fill("n", 4), date = [1, 2, 1, 2],
        flag = [false, true, false, false], x = [1.0, 2.0, 3.0, 4.0]); id = :store,
        time = :date)
    g = group_by(p, :reg)
    em = "mutate: a window function runs over a group that mixes series. Got group " *
        "reg = \"n\" holds the series store = \"A\" and store = \"B\". A lag, lead or " *
        "rolling window " *
        "must not cross series. Group by the id columns as well, group_by(p, :reg, " *
        ":store), or summarize to the new level first, or call as_table first."
    ew = replace(em, "mutate:" => "where:")
    es = "summarize: a window function runs over a group that mixes series. Got group " *
        "reg = \"n\", date = 1 holds the series store = \"A\" and store = \"B\". " *
        "A lag, lead or rolling window must not cross series. Group by the id columns as " *
        "well, " *
        "group_by(p, :reg, :store), or call as_table first."
    @test msg(() -> @mutate(g, y = x |> lag)) == em
    @test msg(() -> @mutate(g, y = x |> lead)) == em
    @test msg(() -> @mutate(g, y = x |> TableOps.lag)) == em
    @test msg(() -> @mutate(g, y = x |> TableOps.lead)) == em
    @test msg(() -> @summarize(g, s = sum(coalesce.(x |> lag, 0.0)))) == es
    @test msg(() -> @summarize(g, s = sum(coalesce.(x |> lead, 0.0)))) == es
    @test msg(() -> @summarize(g, s = sum(coalesce.(x |> TableOps.lag, 0.0)))) == es
    @test msg(() -> @where(g, coalesce.((x |> lag) .> 0, false))) == ew
    @test msg(() -> @where(g, coalesce.((x |> lead) .> 0, false))) == ew
    @test msg(() -> @where(g, coalesce.((x |> TableOps.lag) .> 0, false))) == ew
    # per series they run
    gs = group_by(p, :store)
    @test isequal(@mutate(gs, y = x |> lag).y, [missing, 1.0, missing, 3.0])
    @test isequal(@mutate(gs, y = x |> TableOps.lead).y, [2.0, missing, 4.0, missing])
    @test @summarize(gs, s = sum(coalesce.(x |> lag, 0.0))).s == [0.0, 0.0, 0.0, 0.0]
    @test @where(gs, coalesce.((x |> lag) .> 0, false)).x == [2.0, 4.0]
    # a plain grouped table runs and gives the same as before
    gt = group_by(Table(reg = ["a", "a", "b", "b"], x = [1.0, 2.0, 3.0, 4.0]), :reg)
    @test isequal(@mutate(gt, y = x |> lag).y, [missing, 1.0, missing, 3.0])
    @test isequal(@mutate(gt, y = x |> TableOps.lead).y, [2.0, missing, 4.0, missing])
    @test @summarize(gt, s = sum(coalesce.(x |> lag, 0.0))).s == [1.0, 3.0]
    @test @where(gt, coalesce.((x |> lag) .> 0, false)).x == [2.0, 4.0]
    # a pipe into a lambda or a local function still runs
    h = x -> x .* 2
    @test @mutate(g, y = x |> (v -> v .* 2)).y == [2.0, 4.0, 6.0, 8.0]
    @test @mutate(g, y = x |> $h).y == [2.0, 4.0, 6.0, 8.0]
    @test @mutate(g, y = x |> h).y == [2.0, 4.0, 6.0, 8.0]
    @test @mutate(g, y = x |> sum).y == fill(10.0, 4)

    # a single call in where
    @test msg(() -> @where(g, lag(flag))) == ew
    @test msg(() -> @where(g, lead(flag))) == ew
    @test msg(() -> @where(g, TableOps.lag(flag))) == ew
    @test msg(() -> @where(g, prevflag(flag))) == ew
    @test msg(() -> where(g, :flag => lag)) == ew
    @test msg(() -> where(g, :flag => prevflag)) == ew
    @test nrow(@where(group_by(p, :reg, :store), lag(flag))) == 0
    @test @where(group_by(p, :reg, :store), lead(flag)).x == [1.0]
    @test @where(gs, TableOps.lead(flag)).x == [1.0]
    @test nrow(@where(gs, prevflag(flag))) == 0
    gtf = group_by(Table(reg = ["a", "a", "b", "b"], f = [false, true, false, true]), :reg)
    @test nrow(@where(gtf, lag(f))) == 0
    @test nrow(@where(gtf, prevflag(f))) == 0
    @test @where(gtf, lead(f)).f == [false, false]
end

@testset "a Bool id suggests false" begin
    @test msg(() -> PanelTable((s = [true, missing], t = [1, 2]); id = :s, time = :t)) ==
        "PanelTable: an id column holds missing. Got s is missing in row 2. A series " *
        "with no id would merge unrelated rows; drop those rows first, for example " *
        "where(t, :s => each(!ismissing)), or give them an id, for example " *
        "mutate(t, s = :s => each(x -> coalesce(x, false)))."
    t = (s = [true, missing], t = [1, 2])
    @test PanelTable(mutate(Table(t), s = :s => each(x -> coalesce(x, false)));
        id = :s, time = :t).s == [false, true]
end

@testset "windows through a wrapped helper and a helper as a value" begin
    P = PanelTable((store = ["A", "A", "A", "B", "B", "B"], region = fill("R", 6),
        date = [1, 2, 3, 1, 2, 3], x = [1.0, 2, 3, 10, 20, 30]); id = :store, time = :date)
    G = group_by(P, :region)
    Gs = group_by(P, :store)
    Gt = group_by(Table(g = ["a", "a", "b", "b"], x = [1.0, 2, 3, 4]), :g)
    em = "mutate: a window function runs over a group that mixes series. Got group " *
        "region = \"R\" holds the series store = \"A\" and store = \"B\". A lag, lead or " *
        "rolling window " *
        "must not cross series. Group by the id columns as well, group_by(p, :region, " *
        ":store), or summarize to the new level first, or call as_table first."
    ew = replace(em, "mutate:" => "where:")
    es = "summarize: a window function runs over a group that mixes series. Got group " *
        "region = \"R\", date = 1 holds the series store = \"A\" and store = \"B\". " *
        "A lag, lead or rolling window must not cross series. Group by the id columns as " *
        "well, " *
        "group_by(p, :region, :store), or call as_table first."
    ds = [missing, 1.0, 2.0, missing, 10.0, 20.0]
    dt = [missing, 1.0, missing, 3.0]

    # the trait sees through a composition and a fixed argument
    @test window_function(lag ∘ identity) === true
    @test window_function(identity ∘ lead) === true
    @test window_function(sum ∘ identity) === false
    @test window_function(Base.Fix2(lag, 1)) === true
    @test window_function(Base.Fix1(lead, [1.0])) === true
    @test window_function(Base.Fix2(sum, 1)) === false
    @test window_function(Base.Fix2(lag ∘ identity, 1)) === true

    # the function form
    @test msg(() -> mutate(G, d = :x => lag ∘ identity)) == em
    @test msg(() -> mutate(G, d = :x => Base.Fix2(lag, 1))) == em
    @test msg(() -> where(G, :x => (coalesce ∘ lag))) == ew
    @test isequal(mutate(Gs, d = :x => lag ∘ identity).d, ds)
    @test isequal(mutate(Gs, d = :x => Base.Fix2(lag, 1)).d, ds)
    @test isequal(mutate(Gt, d = :x => lag ∘ identity).d, dt)
    @test isequal(mutate(Gt, d = :x => Base.Fix2(lag, 1)).d, dt)

    # the macro form: a helper as a value or through a local alias
    @test msg(() -> @mutate(G, d = only(map(lag, [x])))) == em
    @test msg(() -> @mutate(G, d = (lag ∘ identity)(x))) == em
    @test msg(() -> @mutate(G, d = begin g = lag; g(x) end)) == em
    @test msg(() -> @mutate(G, d = let g = lag; g(x) end)) == em
    @test msg(() -> @mutate(G, d = Base.Fix2(lag, 1)(x))) == em
    @test msg(() -> @mutate(G, d = foldl((a, h) -> h(a), [lag]; init = x))) == em
    @test msg(() -> @mutate(G, d = only(map(lead, [x])))) == em
    @test msg(() -> @where(G, coalesce.(only(map(lag, [x])) .> 0, false))) == ew
    @test msg(() -> @where(G, coalesce.((lag ∘ identity)(x) .> 0, false))) == ew
    @test msg(() -> @summarize(G, s = sum(coalesce.(only(map(lag, [x])), 0.0)))) == es
    @test msg(() -> @summarize(G, s = sum(coalesce.((lag ∘ identity)(x), 0.0)))) == es
    for gg in (Gs, Gt)
        r = gg === Gs ? ds : dt
        @test isequal(@mutate(gg, d = only(map(lag, [x]))).d, r)
        @test isequal(@mutate(gg, d = (lag ∘ identity)(x)).d, r)
        @test isequal(@mutate(gg, d = begin g = lag; g(x) end).d, r)
        @test isequal(@mutate(gg, d = let g = lag; g(x) end).d, r)
        @test isequal(@mutate(gg, d = Base.Fix2(lag, 1)(x)).d, r)
        @test isequal(@mutate(gg, d = foldl((a, h) -> h(a), [lag]; init = x)).d, r)
    end
    @test @where(Gs, coalesce.((lag ∘ identity)(x) .> 0, false)).x ==
        [2.0, 3.0, 20.0, 30.0]
    @test @summarize(Gt, s = sum(coalesce.((lag ∘ identity)(x), 0.0))).s == [1.0, 3.0]
    # a variable that is not a function does not trigger the check
    k = 2
    @test @mutate(G, d = x .+ only(map(identity, [k]))).d == [3.0, 4, 5, 12, 22, 32]
    # a column named like a window helper is a column
    G2 = group_by(PanelTable((store = ["A", "A", "B", "B"], region = fill("R", 4),
        date = [1, 2, 1, 2], lag = [1.0, 2, 3, 4]); id = :store, time = :date), :region)
    @test @mutate(G2, d = lag .+ 1).d == [2.0, 3, 4, 5]
    @test @summarize(G2, s = sum(lag)).s == [4.0, 6.0]
end

@testset "windows through an interpolated function used as a value" begin
    P = PanelTable((store = ["A", "A", "A", "B", "B", "B"], region = fill("R", 6),
        date = [1, 2, 3, 1, 2, 3], x = [1.0, 2, 3, 10, 20, 30]); id = :store, time = :date)
    G = group_by(P, :region)
    Gs = group_by(P, :store)
    Gt = group_by(Table(g = ["a", "a", "b", "b"], x = [1.0, 2, 3, 4]), :g)
    em = "mutate: a window function runs over a group that mixes series. Got group " *
        "region = \"R\" holds the series store = \"A\" and store = \"B\". A lag, lead or " *
        "rolling window " *
        "must not cross series. Group by the id columns as well, group_by(p, :region, " *
        ":store), or summarize to the new level first, or call as_table first."
    ew = replace(em, "mutate:" => "where:")
    es = "summarize: a window function runs over a group that mixes series. Got group " *
        "region = \"R\", date = 1 holds the series store = \"A\" and store = \"B\". " *
        "A lag, lead or rolling window must not cross series. Group by the id columns as " *
        "well, " *
        "group_by(p, :region, :store), or call as_table first."
    ds = [missing, 1.0, 2.0, missing, 10.0, 20.0]
    dt = [missing, 1.0, missing, 3.0]
    f = lag
    @test msg(() -> @mutate(G, d = ($f ∘ identity)(x))) == em
    @test msg(() -> @mutate(G, d = only(map($f, [x])))) == em
    @test msg(() -> @mutate(G, d = let g = $f; g(x) end)) == em
    @test msg(() -> @where(G, coalesce.(only(map($f, [x])) .> 0, false))) == ew
    @test msg(() -> @summarize(G, s = sum(coalesce.(only(map($f, [x])), 0.0)))) == es
    @test isequal(@mutate(Gs, d = ($f ∘ identity)(x)).d, ds)
    @test isequal(@mutate(Gs, d = only(map($f, [x]))).d, ds)
    @test isequal(@mutate(Gs, d = let g = $f; g(x) end).d, ds)
    @test isequal(@mutate(Gt, d = ($f ∘ identity)(x)).d, dt)
    @test isequal(@mutate(Gt, d = only(map($f, [x]))).d, dt)
    @test isequal(@mutate(Gt, d = let g = $f; g(x) end).d, dt)
    # a value that is not a function stays harmless
    k, s = 2, "abc"
    v = [1.0, 1, 1, 1, 1, 1]
    @test @mutate(G, d = x .+ only(map(identity, [$k]))).d == [3.0, 4, 5, 12, 22, 32]
    @test @mutate(G, d = x .+ $k).d == [3.0, 4, 5, 12, 22, 32]
    @test @mutate(G, d = $v .+ x).d == [2.0, 3, 4, 11, 21, 31]
    @test @mutate(G, d = x .+ length($s)).d == [4.0, 5, 6, 13, 23, 33]
    @test @mutate(G, d = [$s][1] .* string.(x)).d == ["abc1.0", "abc2.0", "abc3.0",
        "abc10.0", "abc20.0", "abc30.0"]
end

@testset "windows through a qualified path used as a value" begin
    P = PanelTable((store = ["A", "A", "A", "B", "B", "B"], region = fill("R", 6),
        date = [1, 2, 3, 1, 2, 3], x = [1.0, 2, 3, 10, 20, 30]); id = :store, time = :date)
    G = group_by(P, :region)
    Gs = group_by(P, :store)
    Gt = group_by(Table(g = ["a", "a", "b", "b"], x = [1.0, 2, 3, 4]), :g)
    em = "mutate: a window function runs over a group that mixes series. Got group " *
        "region = \"R\" holds the series store = \"A\" and store = \"B\". A lag, lead or " *
        "rolling window " *
        "must not cross series. Group by the id columns as well, group_by(p, :region, " *
        ":store), or summarize to the new level first, or call as_table first."
    es = "summarize: a window function runs over a group that mixes series. Got group " *
        "region = \"R\", date = 1 holds the series store = \"A\" and store = \"B\". " *
        "A lag, lead or rolling window must not cross series. Group by the id columns as " *
        "well, " *
        "group_by(p, :region, :store), or call as_table first."
    @test msg(() -> @mutate(G, d = only(map(TableOps.lag, [x])))) == em
    @test msg(() -> @summarize(G, s = sum(coalesce.(only(map(TableOps.lead, [x])),
        0.0)))) == es
    ds = [missing, 1.0, 2.0, missing, 10.0, 20.0]
    @test isequal(@mutate(Gs, d = only(map(TableOps.lag, [x]))).d, ds)
    @test isequal(@mutate(P, d = only(map(TableOps.lag, [x]))).d, ds)
    @test isequal(@mutate(Gt, d = only(map(TableOps.lag, [x]))).d,
        [missing, 1.0, missing, 3.0])
    # a qualified value that is not a function stays harmless
    @test @mutate(G, d = x .+ Base.pi).d ≈ [1.0, 2, 3, 10, 20, 30] .+ π
    @test @mutate(G, d = Base.Float64.(x)).d == [1.0, 2, 3, 10, 20, 30]
    @test @mutate(G, d = x .+ only(map(Base.identity, [Base.MathConstants.e]))).d ≈
        [1.0, 2, 3, 10, 20, 30] .+ ℯ
end
dg = (s = ["a", "a", "a", "b", "b"], t = [1, 2, 5, 3, 6], x = [1.0, 2.0, 5.0, 3.0, 6.0],
      k = ["p", "q", "r", "s", "u"], n = [1, 2, 5, 3, 6])
pg = PanelTable(dg; id = :s, time = :t)
const OFFBASE = "Every time of a series must be its first time plus a whole number of " *
    "steps: check step, or move the times onto the grid first."
const OFFFIX = OFFBASE * " A month-end series is " *
    "on the grid of Month(1) only if it starts on a 31st: start it there, or store " *
    "the first day of each month."

const OFFFLOAT = "Every time of a series must be its first time plus a whole number " *
    "of steps: check step, or move the times onto the grid first. A float step such " *
    "as 0.1 has rounding error: use integer times, for example tenths as integers."

@testset "has_gaps" begin
    @test has_gaps(pg; step = 1) === true
    @test has_gaps(; step = 1)(pg) === true && (pg |> has_gaps(step = 1)) === true
    @test has_gaps(where(pg, :s => each(==("b"))); step = 3) === false     # 3, 6
    @test has_gaps(where(pg, :s => each(==("b"))); step = 1) === true
    @test has_gaps(PanelTable((s = ["a", "a"], t = [1, 2]); id = :s,
        time = :t); step = 1) === false
    # a grouped panel
    @test has_gaps(group_by(pg, :s); step = 1) === true
    # no rows, one row, one series with no id
    @test has_gaps(PanelTable((t = Int[],); time = :t); step = 1) === false
    @test has_gaps(PanelTable((t = [7],); time = :t); step = 1) === false
    @test has_gaps(PanelTable((t = [3, 1, 2],); time = :t); step = 1) === false
    @test has_gaps(PanelTable((t = [3, 1, 5],); time = :t); step = 2) === false
    # the steps of other kinds of time
    @test has_gaps(PanelTable((t = [0.5, 1.5, 3.5],); time = :t); step = 1.0) === true
    @test has_gaps(PanelTable((t = [0.5, 1.5, 2.5],); time = :t); step = 1) === false
    @test has_gaps(PanelTable((t = [0.0, 0.5, 1.0],); time = :t); step = 0.5) === false
    @test has_gaps(PanelTable((t = [1//2, 1, 3//2],); time = :t); step = 1//2) === false
    @test has_gaps(PanelTable((t = UInt8[1, 2, 255],); time = :t); step = 1) === true
    @test has_gaps(PanelTable((t = Int8[-128, 127],); time = :t); step = 255) === false
    @test has_gaps(PanelTable((t = [1, 10^15],); time = :t); step = 1) === true
    @test has_gaps(PanelTable((t = [0,
        typemax(Int)],); time = :t); step = typemax(Int)) === false
    @test has_gaps(PanelTable((t = um(Int)[1, 3],); time = :t); step = 1) === true
    D, d = Dates, Dates.Date(2020, 1, 31)
    day = PanelTable((t = [d, d + D.Day(1), d + D.Day(3)],); time = :t)
    @test has_gaps(day; step = D.Day(1)) === true &&
        has_gaps(day; step = D.Day(1) * 1) === true
    @test has_gaps(PanelTable((t = [d, d + D.Day(7),
        d + D.Day(14)],); time = :t); step = D.Week(1)) === false
    @test has_gaps(PanelTable((t = [d, d + D.Day(7),
        d + D.Day(14)],); time = :t); step = D.Day(7)) === false
    # month ends: t0 + k * step, so no false gaps
    me = [D.Date(2020, 1, 31), D.Date(2020, 2, 29), D.Date(2020, 3, 31), D.Date(2020, 4,
        30)]
    @test has_gaps(PanelTable((t = me,); time = :t); step = D.Month(1)) === false
    @test has_gaps(PanelTable((t = me[[1, 2, 4]],); time = :t); step = D.Month(1)) === true
    @test has_gaps(PanelTable((t = [D.Date(2020, 1, 31), D.Date(2021, 1,
        31)],); time = :t); step = D.Year(1)) === false
    @test has_gaps(PanelTable((t = [D.Date(2020, 2, 29), D.Date(2024, 2,
        29)],); time = :t); step = D.Year(1)) === true
    h = D.DateTime(2020, 1, 1)
    @test has_gaps(PanelTable((t = [h, h + D.Hour(1),
        h + D.Hour(2)],); time = :t); step = D.Hour(1)) === false
    @test has_gaps(PanelTable((t = [h,
        h + D.Hour(2)],); time = :t); step = D.Minute(30)) === true
    # an unsorted input is sorted first
    @test has_gaps(PanelTable((t = [3, 1, 2, 5],); time = :t); step = 1) === true
    # errors
    @test msg(() -> has_gaps(pg)) == "has_gaps: step is required. Got no step. Write " *
        "has_gaps(p; step = 1), or step = Day(1) for dates."
    @test msg(() -> has_gaps(; step = nothing)) == msg(() -> has_gaps(pg))
    for st in (0, -1, 0.0, -0.5)
        @test msg(() -> has_gaps(pg; step = st)) == "has_gaps: step must move time " *
            "forward. Got $st. Use a positive step such as 1 or Day(1)."
    end
    @test msg(() -> has_gaps(pg; step = NaN)) == "has_gaps: step must move time forward. " *
        "Got NaN. Use a positive step such as 1 or Day(1)."
    @test msg(() -> has_gaps(pg; step = Inf)) == "has_gaps: step must move time forward. " *
        "Got Inf. Use a positive step such as 1 or Day(1)."
    @test msg(() -> has_gaps(day; step = D.Day(0))) == "has_gaps: step must move time " *
        "forward. Got 0 days. Use a positive step such as 1 or Day(1)."
    @test msg(() -> has_gaps(day; step = D.Day(-1))) == "has_gaps: step must move time " *
        "forward. Got -1 day. Use a positive step such as 1 or Day(1)."
    @test msg(() -> has_gaps(pg; step = "a")) == "has_gaps: step cannot be added to the " *
        "time column. Got \"a\" of type String for times of type Int64. Use a step of " *
        "the time's own kind: a number for numbers, Day(1) or Month(1) for dates."
    @test msg(() -> has_gaps(pg; step = D.Day(1))) == "has_gaps: step cannot be added to " *
        "the time column. Got 1 day of type $(D.Day) for times of type Int64. Use a step " *
        "of the time's own kind: a number for numbers, Day(1) or Month(1) for dates."
    @test msg(() -> has_gaps(day; step = 1)) == "has_gaps: step cannot be added to the " *
        "time column. Got 1 of type Int64 for times of type " *
            "$(Dates.Date). Use a step of the time's own kind: a " *
        "number for numbers, Day(1) or Month(1) for dates."
    # a time between two grid points
    @test msg(() -> has_gaps(pg; step = 3)) == "has_gaps: a time is not on the grid of " *
        "its series. Got t = 2 in the series s = \"a\", the grid is 1 + k * 3. " * OFFBASE
    @test msg(() -> has_gaps(PanelTable((t = [0.0, 0.1, 0.3],); time = :t); step = 0.1)) ==
        "has_gaps: a time is not on the grid of its series. Got t = 0.3, the grid is " *
        "0.0 + k * 0.1. " * OFFFLOAT
    fe = [D.Date(2021, 2, 28), D.Date(2021, 3, 31)]           # starts on a short month
    @test msg(() -> has_gaps(PanelTable((t = fe,); time = :t); step = D.Month(1))) ==
        "has_gaps: a time is not on the grid of its series. Got t = 2021-03-31, the grid " *
        "is 2021-02-28 + k * 1 month. " * OFFFIX
    @test msg(() -> has_gaps(Table(; a = [1]); step = 1)) == "has_gaps: needs a " *
        "PanelTable. Got Table. Make one with PanelTable(t; id = :store, time = :date)."
    @test msg(() -> has_gaps(3; step = 1)) == "has_gaps: input is not a Tables.jl " *
        "table. Got Int64. Pass a NamedTuple of vectors, a vector of NamedTuples or " *
        "another Tables.jl table; collect a generator first: Table(collect(x))."
end

@testset "fill_gaps" begin
    r = check_forms_agree(fill_gaps, pg; step = 1)
    @test r isa PanelTable && names(r) == [:s, :t, :x, :k, :n]
    @test r.s == ["a", "a", "a", "a", "a", "b", "b", "b", "b"]
    @test r.t == [1, 2, 3, 4, 5, 3, 4, 5, 6]
    @test isequal(r.x, [1.0, 2.0, missing, missing, 5.0, 3.0, missing, missing, 6.0])
    @test isequal(r.k, ["p", "q", missing, missing, "r", "s", missing, missing, "u"])
    @test isequal(r.n, [1, 2, missing, missing, 5, 3, missing, missing, 6])
    @test eltype(r.s) == String && eltype(r.t) == Int && eltype(r.x) == um(Float64)
    @test eltype(r.k) == um(String) && eltype(r.n) == um(Int)
    @test gf(r, :id) == [:s] && gf(r, :time) == :t &&
        ser(r).codes == [1, 1, 1, 1, 1, 2, 2, 2, 2]
    @test ser(r).starts == [1, 6, 10] && nseries(r) == 2 && !has_gaps(r; step = 1)
    @test pg.t == [1, 2, 5, 3, 6]                                   # the input is unchanged
    # values to fill
    r = fill_gaps(pg; step = 1, fill = (x = 0.0, k = "none", n = 0))
    @test r.x == [1.0, 2.0, 0.0, 0.0, 5.0, 3.0, 0.0, 0.0, 6.0] && eltype(r.x) == Float64
    @test r.k == ["p", "q", "none", "none", "r", "s", "none", "none", "u"] &&
        eltype(r.k) == String
    @test r.n == [1, 2, 0, 0, 5, 3, 0, 0, 6] && eltype(r.n) == Int
    r = fill_gaps(pg; step = 1, fill = (x = 0,))                    # Int joins Float64
    @test eltype(r.x) == Float64 && r.x[3] == 0.0 && eltype(r.n) == um(Int)
    # Float64 widens an Int column
    r = fill_gaps(pg; step = 1, fill = (n = 0.5,))
    @test eltype(r.n) == Float64 && r.n == [1.0, 2.0, 0.5, 0.5, 5.0, 3.0, 0.5, 0.5, 6.0]
    r = fill_gaps(pg; step = 1, fill = (n = missing,))
    @test eltype(r.n) == um(Int) && isequal(r.n[3], missing)
    r = fill_gaps(pg; step = 1, fill = (n = Int8(0),))
    @test eltype(r.n) == Int
    pm2 = PanelTable((s = ["a", "a"], t = [1, 3], x = um(Int)[1, missing]); id = :s,
        time = :t)
    # a nullable column stays so
    r = fill_gaps(pm2; step = 1, fill = (x = 7,))
    @test isequal(r.x, [1, 7, missing]) && eltype(r.x) == um(Int)
    # no gap: the panel itself
    full = PanelTable((s = ["a", "a"], t = [1, 2], x = [1, 2]); id = :s, time = :t)
    @test fill_gaps(full; step = 1) === full &&
        fill_gaps(full; step = 1, fill = (x = 0.5,)) === full
    # one series with no id, no rows, one row
    p0 = PanelTable((t = [4, 1, 2], x = [40, 10, 20]); time = :t)
    r = fill_gaps(p0; step = 1)
    @test r.t == [1, 2, 3, 4] && isequal(r.x, [10, 20, missing, 40]) &&
        gf(r, :id) == Symbol[]
    @test ser(r).starts == [1, 5]
    pe = PanelTable((s = String[], t = Int[], x = Float64[]); id = :s, time = :t)
    @test fill_gaps(pe; step = 1) === pe
    p1 = PanelTable((s = ["a"], t = [5], x = [1.0]); id = :s, time = :t)
    @test fill_gaps(p1; step = 1) === p1
    # two id columns and an id column with several types
    p2 = PanelTable((a = [1, 1, 2, 2], b = ["x", "x", "y", "y"], t = [1, 3, 10, 12],
        v = 1:4);
        id = [:a, :b], time = :t)
    r = fill_gaps(p2; step = 1)
    @test r.t == [1, 2, 3, 10, 11, 12] && r.a == [1, 1, 1, 2, 2, 2] &&
        r.b == ["x", "x", "x", "y", "y", "y"]
    @test isequal(r.v, [1, missing, 2, 3, missing, 4])
    @test fill_gaps(p2; step = 2).t == [1, 3, 10, 12]
    # Dates, month ends, other types of time and step
    D, d = Dates, Dates.Date(2020, 1, 1)
    pdt = PanelTable((s = ["a", "a", "a"], t = [d, d + D.Day(1), d + D.Day(4)], x = [1, 2,
        3]);
        id = :s, time = :t)
    r = fill_gaps(pdt; step = D.Day(1))
    @test r.t == [d + D.Day(k) for k in 0:4] && isequal(r.x, [1, 2, missing, missing, 3])
    @test eltype(r.t) == D.Date
    me = [D.Date(2020, 1, 31), D.Date(2020, 2, 29), D.Date(2020, 5, 31)]
    r = fill_gaps(PanelTable((t = me, x = [1, 2, 3]); time = :t); step = D.Month(1))
    @test r.t == [D.Date(2020, 1, 31), D.Date(2020, 2, 29), D.Date(2020, 3, 31),
        D.Date(2020, 4, 30), D.Date(2020, 5, 31)]
    h = D.DateTime(2020, 1, 1)
    r = fill_gaps(PanelTable((t = [h, h + D.Hour(3)],); time = :t); step = D.Hour(1))
    @test r.t == [h + D.Hour(k) for k in 0:3] && eltype(r.t) == D.DateTime
    r = fill_gaps(PanelTable((t = [0.5, 1.5, 3.5], x = [1, 2, 3]); time = :t); step = 1.0)
    @test r.t == [0.5, 1.5, 2.5, 3.5] && eltype(r.t) == Float64
    r = fill_gaps(PanelTable((t = [1//2, 3//2], x = [1, 2]); time = :t); step = 1//4)
    @test r.t == [1//2, 3//4, 1, 5//4, 3//2]
    r = fill_gaps(PanelTable((t = UInt8[1, 199], x = [1, 2]); time = :t); step = 99)
    @test r.t == UInt8[1, 100, 199] && eltype(r.t) == UInt8
    r = fill_gaps(PanelTable((t = UInt8[1, 4], x = [1, 2]); time = :t); step = 1)
    @test r.t == UInt8[1, 2, 3, 4] && eltype(r.t) == UInt8
    r = fill_gaps(PanelTable((t = Int8[-128, -126], x = [1, 2]); time = :t); step = Int8(1))
    @test r.t == Int8[-128, -127, -126] && eltype(r.t) == Int8
    r = fill_gaps(PanelTable((t = um(Int)[1, 3], x = [1, 2]); time = :t); step = 1)
    @test r.t == [1, 2, 3] && eltype(r.t) == um(Int)
    # a lag over a filled panel is a lag in time
    r = mutate(fill_gaps(pg; step = 1); prev = :x => lag)
    @test isequal(r.prev, [missing, 1.0, 2.0, missing, missing, missing, 3.0, missing,
        missing])
    # errors
    @test msg(() -> fill_gaps(pg)) == "fill_gaps: step is required. Got no step. Write " *
        "fill_gaps(p; step = 1), or step = Day(1) for dates."
    @test msg(() -> fill_gaps(; fill = (x = 0,))) == msg(() -> fill_gaps(pg))
    @test msg(() -> fill_gaps(pg; step = 0)) == "fill_gaps: step must move time forward. " *
        "Got 0. Use a positive step such as 1 or Day(1)."
    @test msg(() -> fill_gaps(pg; step = 3)) == "fill_gaps: a time is not on the grid of " *
        "its series. Got t = 2 in the series s = \"a\", the grid is 1 + k * 3. " * OFFBASE
    @test msg(() -> fill_gaps(pg; step = 1, fill = (s = "z",))) == "fill_gaps: a fill " *
        "value for an id or time column. Got :s. New rows take the id of their series " *
        "and a time of the grid; leave s out of fill."
    @test msg(() -> fill_gaps(pg; step = 1, fill = (t = 0,))) == "fill_gaps: a fill " *
        "value for an id or time column. Got :t. New rows take the id of their series " *
        "and a time of the grid; leave t out of fill."
    @test msg(() -> fill_gaps(pg; step = 1, fill = (zz = 0,))) == "fill_gaps: column " *
        "not found. Got :zz. Available columns: :s, :t, :x, :k, :n."
    @test msg(() -> fill_gaps(pg; step = 1, fill = (k = 0,))) == "fill_gaps: a fill " *
        "value does not fit its column. Got k holds String, the value 0 has type " *
        "Int64. Give a value of the column's type; numbers combine, other types do not."
    @test msg(() -> fill_gaps(pg; step = 1, fill = (n = "a",))) == "fill_gaps: a fill " *
        "value does not fit its column. Got n holds Int64, the value \"a\" has type " *
        "String. " *
        "Give a value of the column's type; numbers combine, other types do not."
    @test msg(() -> fill_gaps(pg; step = 1, fill = (n = true,))) == "fill_gaps: a fill " *
        "value does not fit its column. Got n holds Int64, the value true has type " *
        "Bool. " *
        "Give a value of the column's type; numbers combine, other types do not."
    @test msg(() -> fill_gaps(pg; step = 1, fill = (x = 2^60 + 1,))) == "fill_gaps: an " *
        "integer fill value has no exact Float64 value. Got x holds Float64, the fill " *
        "value 1152921504606846977 is not exact in Float64. Give a Float64 fill value, " *
        "or an integer up to 2^53."
    @test msg(() -> fill_gaps(pg; step = 1, fill = (x = [1, 2],))) == "fill_gaps: a fill " *
        "value must be one value. Got x = [1, 2]. Give one value, for example x = 0."
    @test msg(() -> fill_gaps(pg; step = 1, fill = (x = nothing,))) == "fill_gaps: a " *
        "fill value cannot be nothing. Got x = nothing. Use missing to leave the rows " *
        "empty, or leave x out of fill."
    @test msg(() -> fill_gaps(pg; step = 1, fill = (x = (1, 2),))) ==
        "fill_gaps: a fill value must be one value. Got x = (1, 2). Give one value, " *
        "for example x = 0."
    @test msg(() -> fill_gaps(pg; step = 1, fill = [:x => 0])) == "fill_gaps: fill must " *
        "be a NamedTuple. Got [:x => 0]. Write fill = (x = 0, label = \"none\"), or " *
            "leave " *
        "it out for missing."
    @test msg(() -> fill_gaps(Table(; a = [1]); step = 1)) == "fill_gaps: needs a " *
        "PanelTable. Got Table. Make one with PanelTable(t; id = :store, time = :date)."
    @test msg(() -> fill_gaps(group_by(pg, :s); step = 1)) == "fill_gaps: new rows " *
        "would belong to no group. Got a grouped panel. Call ungroup first, and group_by " *
        "again afterwards."
    @test msg(() -> fill_gaps(PanelTable((t = [3, 6],); time = :t); step = 1.5)) ==
        "fill_gaps: a grid time is not a value of the time column. Got 4.5, not of " *
        "type Int64. Use a step that keeps the times in the type of the column."
    @test msg(() -> fill_gaps(PanelTable((t = [1, 10^15], x = [1,
        2]); time = :t); step = 1)) ==
        "fill_gaps: too many rows would be added. Got 999999999999998 rows to add to 2 " *
        "rows. Check step: the grid is much finer than the data."
    @test msg(() -> fill_gaps(PanelTable((t = [1, 3, 4],); time = :t); step = 1:2)) ==
        "fill_gaps: step cannot be added to the time column. Got 1:2 of type " *
        "UnitRange{Int64} for times of type " *
        "Int64. Use a step of the time's own kind: a number for numbers, Day(1) or " *
        "Month(1) for dates."
    check_panel_unchanged(p -> fill_gaps(p; step = 1, fill = (x = 0.0,)), pg)
    check_concrete_eltypes(fill_gaps(pg; step = 1))
    @test @inferred(TableOps._fillcol([1, 2], um(Int), [1, 3], 3,
        missing)) isa Vector{um(Int)}
    @test isequal(TableOps._fillcol([1, 2], um(Int), [1, 3], 3, missing), [1, missing, 2])
end

@testset "fill_gaps against a reference" begin
    rng = StableRNG(13)
    for trial in 1:15
        ns = Base.rand(rng, 1:5)
        sid, tm, xs = String[], Int[], Float64[]
        for k in 1:ns
            t0 = Base.rand(rng, -5:5)
            present = [t0 + j for j in 0:Base.rand(rng, 0:12) if j == 0 ||
                Base.rand(rng) < 0.6]
            for t in present
                push!(sid, "s$k"); push!(tm, t); push!(xs, Base.rand(rng))
            end
        end
        p = PanelTable((s = sid, t = tm, x = xs); id = :s, time = :t)
        r = fill_gaps(p; step = 1)
        ref = Dict((sid[i], tm[i]) => xs[i] for i in eachindex(sid))
        rows = Tuple{String,Int}[]
        for s in sort(unique(sid))
            ts = tm[sid .== s]
            append!(rows, [(s, t) for t in minimum(ts):maximum(ts)])
        end
        @test [(r.s[i], r.t[i]) for i in 1:nrow(r)] == rows
        @test all(i -> isequal(r.x[i], get(ref, (r.s[i], r.t[i]), missing)), 1:nrow(r))
        @test has_gaps(p; step = 1) == (length(rows) > length(sid))
        @test !has_gaps(r; step = 1) && ser(r).codes == TableOps._series(pt(r), [:s]).codes
        @test (r === p) == !has_gaps(p; step = 1)
    end
end
@testset "@fill_gaps" begin
    y = @check_macro(fill_gaps(pg; step = 1), @fill_gaps(pg; step = 1))
    @test y isa PanelTable && nrow(y) == 9
    @check_macro(fill_gaps(pg; step = 1, fill = (x = 0.0,)),
        @fill_gaps(pg; step = 1, fill = (x = 0.0,)))
    st, fl = 1, (n = 0,)
    @check_macro(fill_gaps(pg; step = 1, fill = (n = 0,)), @fill_gaps(pg; step = st,
        fill = fl))
    @test isequal(pg |> @fill_gaps(step = 1), fill_gaps(pg; step = 1))
    @test isequal(@fill_gaps(PanelTable(dg; id = :s, time = :t); step = 1),
        fill_gaps(pg; step = 1))
    # a fill_gaps call is the table of @where
    r = @where(fill_gaps(pg; step = 1), t > 4)
    @test r isa PanelTable && r.t == [5, 5, 6]
    @test @mutate(fill_gaps(pg; step = 1), prev = lag(x)) isa PanelTable
    @test msg(() -> @fill_gaps(pg)) == "fill_gaps: step is required. Got no step. Write " *
        "fill_gaps(p; step = 1), or step = Day(1) for dates."
    @test msg(() -> @fill_gaps(Table(; a = [1]); step = 1)) == "fill_gaps: needs a " *
        "PanelTable. Got Table. Make one with PanelTable(t; id = :store, time = :date)."
end

struct Hop
    n::Int
end
Base.:*(k::Int, h::Hop) = Hop(k * h.n)
Base.:+(t::Int, h::Hop) = t + h.n

@testset "gaps: overflow, precision and wrap" begin
    D = Dates
    h0 = D.DateTime(2020, 1, 1)
    # the gap count of all series together does not overflow
    big = PanelTable((s = [1, 1, 2, 2, 3, 3], t = [0, 2^62, 0, 2^62, 0, 2^62]);
        id = :s, time = :t)
    @test has_gaps(big; step = 1) === true
    five = PanelTable((s = repeat(1:5, inner = 2), t = repeat([0, 2^61], 5)); id = :s,
        time = :t)
    @test has_gaps(five; step = 1) === true
    @test msg(() -> fill_gaps(big; step = 1)) == "fill_gaps: too many rows would be " *
        "added. Got 13835058055282163709 rows to add to 6 rows. Check step: the grid " *
        "is much finer than the data."
    @test msg(() -> fill_gaps(five; step = 1)) == "fill_gaps: too many rows would be " *
        "added. Got 11529215046068469755 rows to add to 10 rows. Check step: the grid is " *
        "much finer than the data."
    # grid points that round together are refused
    PREC = " is below the precision of the times, or the times wrap around"
    FIX = ". Use a larger step, or integer times (tenths as integers, not 0.1). A time " *
        "of day wraps at midnight and its step must be under a day: use DateTime for a " *
        "longer step or a series that crosses days."
    pf = PanelTable((t = [1e16, 1e16 + 2, 1e16 + 4],); time = :t)
    for verb in (has_gaps, fill_gaps)
        @test msg(() -> verb(pf; step = 1.25)) == "$(nameof(verb)): step" * PREC *
            ". Got t = 1.0000000000000004e16, step = 1.25" * FIX
    end
    @test msg(() -> fill_gaps(PanelTable((t = [1e16, 1e16 + 6],); time = :t);
        step = 1.5)) == "fill_gaps: step" * PREC * ". Got t = 1.0000000000000006e16, " *
        "step = 1.5" * FIX
    @test msg(() -> has_gaps(PanelTable((s = ["a", "a", "b", "b"],
        t = [1.0, 2.0, 1e16, 1e16 + 2]); id = :s, time = :t); step = 0.5)) ==
        "has_gaps: step" * PREC * ". Got t = 1.0000000000000002e16 in the series s = " *
        "\"b\", step = 0.5" * FIX
    @test msg(() -> fill_gaps(PanelTable((t = Float32[2^24, 2^24 + 4],); time = :t);
        step = 1.0)) == "fill_gaps: a grid time is not a value of the time column. Got " *
        "1.6777217e7, not of type Float32. Use a step that keeps the times in the type " *
        "of the column."
    r = fill_gaps(PanelTable((t = [1e16, 1e16 + 8],); time = :t); step = 4.0)
    @test r.t == [1e16, 1e16 + 4, 1e16 + 8]
    # a time of day wraps at midnight
    # a probe past midnight is no error: the series itself stays in one day
    oneday = PanelTable((t = [D.Time(0), D.Time(23)], x = [1, 2]); time = :t)
    @test has_gaps(oneday; step = D.Minute(1)) === true
    r = fill_gaps(oneday; step = D.Minute(1))
    @test nrow(r) == 1381 && r.t == [D.Time(0) + D.Minute(k) for k in 0:1380] &&
        r.t[end] == D.Time(23) && r.x[[1, end]] == [1, 2]
    # a time past the last grid point of the day is off the grid
    wrap = PanelTable((t = [D.Time(22), D.Time(23, 30)],); time = :t)
    for verb in (has_gaps, fill_gaps)
        @test msg(() -> verb(wrap; step = D.Hour(1))) == "$(nameof(verb)): a time is " *
            "not on the grid of its series. Got t = 23:30:00, the grid is 22:00:00 + k " *
            "* 1 hour. " * OFFBASE * " A month-end series is on the grid of Month(1) " *
            "only if it starts on a 31st: start it there, or store the first day of " *
            "each month."
    end
    # a doubling probe past the target (Int) still finds the grid index
    @test all(k -> TableOps._gridfind(:has_gaps, 0, 3, 3k, 0, 0) == k, 1:300)
    @test all(k -> TableOps._gridfind(:has_gaps, 0, 3, 3k + 1, 0, 0) == 0, 1:300)
    @test has_gaps(PanelTable((t = [0, 1000],); time = :t); step = 1) === true
    @test fill_gaps(PanelTable((t = [0, 1000],); time = :t); step = 1).t == collect(0:1000)
    short = PanelTable((t = [D.Time(0), D.Time(0, 3)], x = [1, 2]); time = :t)
    @test has_gaps(short; step = D.Minute(1)) === true
    @test fill_gaps(short; step = D.Minute(1)).t ==
        [D.Time(0), D.Time(0, 1), D.Time(0, 2), D.Time(0, 3)]
    # a fill value is one value of the column's type
    ONE = "Got x = %s. Give one value, for example x = 0."
    @test msg(() -> fill_gaps(pg; step = 1, fill = (x = (1, 2),))) ==
        "fill_gaps: a fill value must be one value. " * replace(ONE, "%s" => "(1, 2)")
    @test msg(() -> fill_gaps(pg; step = 1, fill = (x = Table(a = [1]),))) ==
        "fill_gaps: a fill value must be one value. " * replace(ONE, "%s" =>
        TableOps._fmt_value(Table(a = [1])))
    @test msg(() -> fill_gaps(pg; step = 1, fill = (x = nothing,))) ==
        "fill_gaps: a fill value cannot be nothing. Got x = nothing. Use missing to " *
        "leave the rows empty, or leave x out of fill."
    # a column of only missing takes the fill's type
    pm = PanelTable((s = ["a", "a"], t = [1, 3], m = [missing, missing]); id = :s,
        time = :t)
    r = fill_gaps(pm; step = 1, fill = (m = 0,))
    @test isequal(r.m, [missing, 0, missing]) && eltype(r.m) == um(Int)
    r = fill_gaps(pm; step = 1, fill = (m = "z",))
    @test isequal(r.m, [missing, "z", missing]) && eltype(r.m) == um(String)
    r = fill_gaps(pm; step = 1)
    @test isequal(r.m, [missing, missing, missing]) && eltype(r.m) == Missing
    # the message of an inexact fill value names the fill, not the column
    @test msg(() -> fill_gaps(pg; step = 1, fill = (x = 2^60 + 1,))) == "fill_gaps: " *
        "an integer fill value has no exact Float64 value. Got x holds Float64, the " *
        "fill value 1152921504606846977 is not exact in Float64. Give a Float64 fill " *
        "value, or an integer up to 2^53."
    # step is not missing
    for f in (has_gaps, fill_gaps)
        STEP = "$(nameof(f)): step cannot be missing. Got missing. Write " *
            "$(nameof(f))(p; step = 1), or step = Day(1) for dates."
        @test msg(() -> f(pg; step = missing)) == STEP
        @test msg(() -> f(; step = missing)) == STEP
    end
    # a float step does not hit the times
    FLOATFIX = "Every time of a series must be its first time plus a whole number of " *
        "steps: check step, or move the times onto the grid first. A float step such " *
        "as 0.1 has rounding error: use integer times, for example tenths as integers."
    @test msg(() -> has_gaps(PanelTable((t = collect(0:0.1:1),); time = :t);
        step = 0.1)) == "has_gaps: a time is not on the grid of its series. Got t = " *
        "0.3, the grid is 0.0 + k * 0.1. " * FLOATFIX
    @test has_gaps(PanelTable((t = [0, 1, 3],); time = :t); step = 1) === true
    # a positive step that does not advance the first time
    @test msg(() -> has_gaps(PanelTable((t = [1e16, 1e16 + 2],); time = :t); step = 0.5)) ==
        "has_gaps: step" * PREC * ". Got t = 1.0000000000000002e16, step = 0.5" * FIX
    @test msg(() -> has_gaps(pg; step = Inf)) == "has_gaps: step must move time " *
        "forward. Got Inf. Use a positive step such as 1 or Day(1)."
    # the outcome does not depend on which series sorts first
    for ids in (["a", "a", "b"], ["b", "b", "a"])
        pa = PanelTable((s = ids, t = [D.Time(8), D.Time(10), D.Time(23)]); id = :s,
            time = :t)
        @test has_gaps(pa; step = D.Hour(2)) === false
        @test fill_gaps(pa; step = D.Hour(2)) === pa
    end
    for ids in (["a", "a", "b"], ["b", "b", "a"])
        pa = PanelTable((s = ids, t = [0.0, 2.0, 2.0^53]); id = :s, time = :t)
        first = ids[1] == "a" ? [0.0, 0.5, 1.0, 1.5, 2.0, 2.0^53] :
            [2.0^53, 0.0, 0.5, 1.0, 1.5, 2.0]
        @test has_gaps(pa; step = 0.5) === true
        @test sort(fill_gaps(pa; step = 0.5).t) == sort(first)
        @test fill_gaps(pa; step = 0.5).s == (ids[1] == "a" ? ["a", "a", "a", "a", "a",
            "b"] : ["a", "b", "b", "b", "b", "b"])
    end
    # a step beyond the range of the grid index
    FAR = ". Got 1. Use a larger step."
    for ts in (Int128[0, 2^62, 2^63], Int128[0, 2^62 + 1], Int128[0, 2^62, typemax(Int)])
        for verb in (has_gaps, fill_gaps)
            @test msg(() -> verb(PanelTable((t = ts,); time = :t); step = 1)) ==
                "$(nameof(verb)): step is far smaller than the time span" * FAR
        end
    end
    # a time of day between the last grid point and midnight is off the grid
    OFFTIME = OFFBASE * " A month-end series is on the grid of Month(1) only if it " *
        "starts on a 31st: start it there, or store the first day of each month."
    @test msg(() -> has_gaps(PanelTable((t = [D.Time(0), D.Time(23, 59, 30)],); time = :t);
        step = D.Minute(1))) == "has_gaps: a time is not on the grid of its series. " *
        "Got t = 23:59:30, the grid is 00:00:00 + k * 1 minute. " * OFFTIME
    @test msg(() -> fill_gaps(PanelTable((t = [D.Time(0), D.Time(23, 58)],); time = :t);
        step = D.Minute(7))) == "fill_gaps: a time is not on the grid of its series. " *
        "Got t = 23:58:00, the grid is 00:00:00 + k * 7 minutes. " * OFFTIME
    # a grid that stalls keeps the precision message
    @test msg(() -> has_gaps(PanelTable((t = [D.Time(1), D.Time(2)],); time = :t);
        step = D.Hour(24))) == "has_gaps: step" * PREC * ". Got t = 02:00:00, step = " *
        "24 hours" * FIX
    # a grid that falls puts the time between its last point and the wrap
    @test msg(() -> has_gaps(PanelTable((t = [D.Time(22), D.Time(23)],); time = :t);
        step = D.Hour(3))) == "has_gaps: a time is not on the grid of its series. Got " *
        "t = 23:00:00, the grid is 22:00:00 + k * 3 hours. " * OFFTIME
    # a fill of floats over integers that floats cannot hold
    pbig = PanelTable((s = ["a", "a"], t = [1, 3], x = [2^53 + 1, 1]); id = :s, time = :t)
    @test msg(() -> fill_gaps(pbig; step = 1, fill = (x = 0.0,))) == "fill_gaps: an " *
        "integer has no exact Float64 value. Got x holds 9007199254740993. Give an " *
        "integer fill value, for example x = 0, or convert the column yourself. " *
        "Float64 holds every integer up to 2^53."
    # a compound period shows its type
    cp = D.Day(1) + D.Hour(0)
    dh = D.DateTime(2020, 1, 1)
    pc = PanelTable((t = [dh, dh + D.Day(1)],); time = :t)
    @test msg(() -> has_gaps(pc; step = cp)) ==
        "has_gaps: step cannot be added to the time column. Got 1 day of type " *
        "$(typeof(cp)) for times of type $(D.DateTime). Use a step of the time's own " *
        "kind: a number for numbers, Day(1) or Month(1) for dates."
    # a negative step is refused by its sign, whatever the rows and their order
    NEG = ". Got -1 hour. Use a positive step such as 1 or Day(1)."
    for (ids, ts) in ((["a", "a"], [D.Time(0), D.Time(23)]),
                      (["b", "b", "a"], [D.Time(0), D.Time(23), D.Time(5)]),
                      (["a", "a"], [D.Time(0), D.Time(22)]))
        pn = PanelTable((s = ids, t = ts); id = :s, time = :t)
        for verb in (has_gaps, fill_gaps)
            @test msg(() -> verb(pn; step = D.Hour(-1))) ==
                "$(nameof(verb)): step must move time forward" * NEG
        end
    end
    @test has_gaps(PanelTable((t = [h0, h0 + D.Minute(45)],); time = :t);
        step = D.Minute(15)) === true
    @test has_gaps(PanelTable((t = [h0, h0 + D.Minute(45)],); time = :t);
        step = D.Minute(45)) === false
    # a step that cannot be compared with zero is tried on every series
    hop = Hop(-1)
    for ids in (["a", "a", "b", "b"], ["b", "b", "a", "a"])
        ph = PanelTable((s = ids, t = [1, 3, 1, 3]); id = :s, time = :t)
        @test msg(() -> has_gaps(ph; step = hop)) == "has_gaps: step must move time " *
            "forward. Got $(string(hop)). Use a positive step such as 1 or Day(1)."
        @test has_gaps(ph; step = Hop(2)) === false
    end
    # a float step below twice the spacing of the times may stall inside a gap
    @test has_gaps(PanelTable((t = [1e16, 1e16 + 4],); time = :t); step = 4.0) === false
    @test has_gaps(PanelTable((t = [1e16, 1e16 + 8],); time = :t); step = 4.0) === true
    for verb in (has_gaps, fill_gaps)
        @test msg(() -> verb(PanelTable((t = [1e16, 1e16 + 8],); time = :t);
            step = 1.5)) == "$(nameof(verb)): step" * PREC * ". Got t = " *
            "1.0000000000000008e16, step = 1.5" * FIX
    end
    @test fill_gaps(PanelTable((t = [0.0, 1.0],); time = :t); step = 0.25).t ==
        [0.0, 0.25, 0.5, 0.75, 1.0]
    # the inner functions stay type-stable
    @test @inferred(TableOps._grid(:has_gaps, pg, 1)) == ([0, 1, 4, 0, 3], 4)
    @test TableOps._grid(:has_gaps, pg, 1) isa Tuple{Vector{Int},Int128}
    ks, times = zeros(Int, 5), [1, 2, 5, 3, 6]
    @test @inferred(TableOps._gridseries!(:has_gaps, ks, times, 1, 3, 1, pg, 1)) == 2
    pos, src, newpos, newt = Vector{Int}(undef, 5), Vector{Int}(undef, 9),
        Vector{Int}(undef, 4), Vector{Int}(undef, 4)
    ks = [0, 1, 4, 0, 3]
    @inferred TableOps._fillpos!(pos, src, newpos, newt, ks, ser(pg), times, 1, pg)
    @test pos == [1, 2, 5, 6, 9] && newpos == [3, 4, 7, 8] && newt == [3, 4, 4, 5]
    @test src == [1, 2, 2, 2, 3, 4, 4, 4, 5]
    @test @inferred(TableOps._gridfind(:has_gaps, 1, 1, 5, 1, 0)) === 4
    @test @inferred(TableOps._gridfind(:has_gaps, 1.0, 0.5, 2.0, 1.5, 1)) === 2
    @test @inferred(TableOps._gridfind(:has_gaps, D.Date(2020, 1, 31), D.Month(1),
        D.Date(2020, 3, 31), D.Date(2020, 2, 29), 1)) === 2
    @test @inferred(TableOps._gridtime(Int8, Int8(1), Int8(2), 3)) === Int8(7)
    @test @inferred(TableOps._gridtime(Float64, 0.5, 1, 3)) === 3.5
    @test @inferred(TableOps._gridtime(D.Date, D.Date(2020, 1, 31), D.Month(1), 1)) ===
        D.Date(2020, 2, 29)
end

@testset "rolling windows over groups that mix series" begin
    g = group_by(pm, :reg)                                      # reg n holds A and B
    em = "mutate: a window function runs over a group that mixes series. Got group " *
        "reg = \"n\" holds the series store = \"A\" and store = \"B\". A lag, lead or " *
        "rolling window must not cross series. Group by the id columns as well, " *
        "group_by(p, :reg, :store), or summarize to the new level first, or call " *
        "as_table first."
    ew = replace(em, "mutate:" => "where:")
    es = "summarize: a window function runs over a group that mixes series. Got group " *
        "reg = \"n\", date = 1 holds the series store = \"A\" and store = \"B\". " *
        "A lag, lead or rolling window must not cross series. Group by the id columns " *
        "as well, group_by(p, :reg, :store), or call as_table first."
    gs = group_by(pm, :reg, :store)
    for f in (rolling_sum, rolling_mean, rolling_min, rolling_max, rolling_var, rolling_std)
        h = Base.Fix2(f, 2)
        # spec function, composed, across, where, summarize
        @test msg(() -> mutate(g; r = :x => h)) == em
        @test msg(() -> mutate(g; z = 1, r = :x => h)) == em
        @test msg(() -> mutate(g; r = :x => h ∘ identity)) == em
        @test msg(() -> mutate(g, across(:x, h))) == em
        @test msg(() -> mutate(g, across(:x, (a = sum, b = h)))) == em
        @test msg(() -> where(g, :x => (coalesce ∘ h))) == ew
        @test msg(() -> summarize(g; r = :x => h)) == es
        @test msg(() -> summarize(g, across(:x, h))) == es
        # the macro: interpolated, aliased, piped or mapped
        @test msg(() -> @mutate(g, r = $f(x, 2))) == em
        @test msg(() -> @mutate(g, r = $f(x, 2; partial = true))) == em
        @test msg(() -> @mutate(g, r = x |> $h)) == em
        @test msg(() -> @mutate(g, r = only(map($h, [x])))) == em
        @test msg(() -> @mutate(g, r = ($h ∘ identity)(x))) == em
        @test msg(() -> @mutate(g, r = begin a = $f; a(x, 2) end)) == em
        @test msg(() -> @where(g, coalesce.($f(x, 2) .> 1, false))) == ew
        @test msg(() -> @summarize(g, r = sum(coalesce.($f(x, 2), 0.0)))) == es
        # grouped by the id too: one series, so it runs
        want = [missing, f([1.0, 2.0], 2)[2], f([2.0, 4.0], 2)[2], missing,
            f([10.0, 20.0], 2)[2]]
        wgs = [want[1:4]; missing]                      # B is split in two groups
        @test isequal(mutate(gs; r = :x => h).r, wgs)
        @test isequal(@mutate(gs, r = $f(x, 2)).r, wgs)
        @test isequal(@mutate(group_by(pm, :store), r = $f(x, 2)).r, want)
        @test isequal(@mutate(pm, r = $f(x, 2)).r, want)
        @test isequal(mutate(pm; r = :x => h).r, want)
    end
    # the names written in a macro expression
    @test msg(() -> @mutate(g, r = rolling_mean(x, 2))) == em
    @test msg(() -> @mutate(g, r = rolling_sum(x, 3; partial = true))) == em
    @test msg(() -> @mutate(g, z = x - rolling_max(x, 2))) == em
    @test msg(() -> (g |> @mutate(z = rolling_var(x, 2)))) == em
    @test msg(() -> @mutate(g, r = rolling(sum, x, 2))) == em
    @test msg(() -> @mutate(g, r = rolling(w -> sum(w), x, 2; partial = true))) == em
    @test msg(() -> @mutate(g, across(x, Base.Fix2(rolling_mean, 2)))) == em
    @test msg(() -> @where(g, coalesce.(rolling_sum(x, 2) .> 1, false))) == ew
    @test msg(() -> @summarize(g, r = sum(coalesce.(rolling_mean(x, 2), 0.0)))) == es
    @test msg(() -> @summarize(g, r = last(rolling(sum, x, 2)))) == es
    @test msg(() -> mutate(group_by(pm, :date); r = :x => Base.Fix2(rolling_sum, 2))) ==
        "mutate: a window function runs over a group that mixes series. Got group " *
        "date = 1 holds the series store = \"A\" and store = \"B\". A lag, lead or " *
        "rolling window must not cross series. Group by the id columns as well, " *
        "group_by(p, :date, :store), or summarize to the new level first, or call " *
        "as_table first."
    # no mixed group, no refusal
    p0 = PanelTable((t = [1, 2, 3, 4], x = [1.0, 2.0, 4.0, 8.0]); time = :t)
    @test isequal(@mutate(p0, r = rolling_mean(x, 2)).r, [missing, 1.5, 3.0, 6.0])
    @test @mutate(g, r = sum(x)).r == [17.0, 17.0, 17.0, 17.0, 20.0]
    # an unmarked user function runs, as for lag
    @test mutate(g; r = :x => (x -> rolling_sum(x, 2))) isa GroupedTable{PanelTable}
    # an ungrouped panel runs them per series
    @test isequal(@mutate(pm, r = rolling(sum, x, 2)).r, [missing, 3.0, 6.0, missing, 30.0])
    @test isequal(mutate(pm; r = :x => Base.Fix2(rolling_sum, 3)).r,
        [missing, missing, 7.0, missing, missing])
    @test @mutate(pm, r = rolling_sum(x, 3; partial = true)).r ==
        [1.0, 3.0, 7.0, 10.0, 30.0]
    @test @where(pm, coalesce.(rolling_sum(x, 2) .> 5, false)).x == [4.0, 20.0]
end

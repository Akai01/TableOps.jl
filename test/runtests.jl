using Test
using TableOps
import Aqua

include("checks.jl")

@testset "TableOps" begin
    include("test_errors.jl")
    include("test_table.jl")
    include("test_show.jl")
    include("test_selectors.jl")
    include("test_specs.jl")
    include("test_columns.jl")
    include("test_rows.jl")
    include("test_grouping.jl")
    include("test_summarize.jl")
    include("test_statistics.jl")
    include("test_macros.jl")
    include("test_helpers.jl")
    include("test_window.jl")
    include("test_panel.jl")
    include("test_joins.jl")
    include("test_combine.jl")
    include("test_compat.jl")

    @testset "Aqua quality checks" begin
        Aqua.test_all(TableOps; ambiguities=false)
        Aqua.test_ambiguities(TableOps)
    end
end

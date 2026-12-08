"""
    TableOps

Fast, tidyverse- and SQL-style table verbs for any Tables.jl table.
"""
module TableOps

import Tables

export Table, as_table, nrow, ncol, glimpse
export AbstractSelector, resolve, everything, of_type, except
export each
export select, rename, relocate, pull, mutate
export @select, @rename, @relocate, @pull, @mutate, @where, @arrange, @distinct, @slice,
    @slice_head, @slice_tail, @slice_min, @slice_max, @slice_sample, @group_by, @ungroup,
    @summarize, @summarise, @tally, @fill_gaps, @inner_join, @left_join, @right_join,
    @full_join, @semi_join, @anti_join, @cross_join, @bind_rows, @bind_cols
export where, arrange, desc, distinct
export slice, slice_head, slice_tail, slice_min, slice_max, slice_sample
export GroupedTable, group_by, ungroup
export summarize, summarise, grouped_reduce, n_distinct, tally
export lag, lead, row_number, min_rank, dense_rank, percent_rank, cume_dist, ntile
export between, case_when, window_function, across
export rolling_sum, rolling_mean, rolling_min, rolling_max, rolling_var, rolling_std,
    rolling
export PanelTable, panel_id, panel_time, nseries, series_ids, has_gaps, fill_gaps
export inner_join, left_join, right_join, full_join, semi_join, anti_join, cross_join
export bind_rows, bind_cols

include("errors.jl")
include("table.jl")
include("show.jl")
include("selectors.jl")
include("specs.jl")
include("columns.jl")
include("rows.jl")
include("grouping.jl")
include("summarize.jl")
include("helpers.jl")
include("window.jl")
include("panel.jl")
include("joins.jl")
include("combine.jl")
include("macros.jl")

end

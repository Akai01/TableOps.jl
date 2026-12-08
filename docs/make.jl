# Unregistered: develop the package so docs resolve.
using Pkg
Pkg.develop(PackageSpec(path = dirname(@__DIR__)))

using Documenter
using TableOps

const REPO_URL = "https://github.com/Akai01/TableOps.jl"

# Source links need a git commit; skip them without one.
const HAS_COMMIT = try
    success(`git -C $(dirname(@__DIR__)) rev-parse --verify --quiet HEAD`)
catch
    false
end

# The design page is one long reference; allow its size.
const sizes = (size_threshold_warn = 200 * 2^10, size_threshold = 300 * 2^10)

const format = HAS_COMMIT ?
    Documenter.HTML(; prettyurls = get(ENV, "CI", nothing) == "true",
                    canonical = "https://Akai01.github.io/TableOps.jl",
                    repolink = REPO_URL, sizes...) :
    Documenter.HTML(; prettyurls = get(ENV, "CI", nothing) == "true",
                    edit_link = nothing, repolink = nothing, sizes...)

const repo_kwargs = HAS_COMMIT ?
    (repo = "$(REPO_URL)/blob/{commit}{path}#{line}",) :
    (remotes = nothing,)

makedocs(;
    sitename = "TableOps.jl",
    modules = [TableOps],
    authors = "Resul Akay and contributors",
    format,
    pages = [
        "Home" => "index.md",
        "Column pickers" => "pickers.md",
        "Column specifications" => "specs.md",
        "Column verbs" => "columns.md",
        "Row verbs" => "rows.md",
        "Grouping" => "grouping.md",
        "Joins" => "joins.md",
        "Combining tables" => "combine.md",
        "Panels" => "panels.md",
        "Helpers" => "helpers.md",
        "Rolling windows" => "windows.md",
        "Macros" => "macros.md",
        "Design" => "design.md",
    ],
    checkdocs = :exports,
    repo_kwargs...,
)

# Deploys only in CI with a deploy key or token.
deploydocs(
    repo = "github.com/Akai01/TableOps.jl.git",
    devbranch = "main",
    push_preview = true,
)

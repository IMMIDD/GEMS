###
### POPULATIONS (TYPE DEFINITION & BASIC FUNCTIONALITY)
###
export Population
export populationfile, params
export add!, remove!, individuals, maxage, num_of_infected, issubset
export save, dataframe
export size, count, each!, first
export get_individual_by_id

# supertype for the ActivityPlanStore, declared early so Population can type its field
abstract type AbstractActivityPlanStore end

"""
    Population

A Type for a simple population. Acts as a container for a collection of individuals.

# Fields
- `individuals::Vector{Individual}`: List of associated individuals
- `maxage`: Age of the oldest individual
- `minid`: smallest id of any individual
- `maxid`: largest id of any individual
- `activity_plans`: every individual's setting memberships, see `ActivityPlanStore`
"""
mutable struct Population
    individuals::Vector{Individual}
    params::Dict{String, Any}
    maxage::Int8 # maximum age of any individual. Is updated upon first call of maxage function (for caching)
    minid::Int32 # smallest id of any individual.
    maxid::Int32 # largest id of any individual.
    id_map::Vector{Int32} # Maps (id - minid + 1) to the individual's index in the `individuals` array. Needed for O(1) lookups.
    # concrete ActivityPlanStore is defined later; activity_plans(pop) narrows this back
    activity_plans::AbstractActivityPlanStore

    @doc """
        make_id_map!(population::Population)

    Creates an `id_map` for the given Population to avoid missmatches later.
    """
    function make_id_map!(pop::Population)
        map_size = isempty(pop.individuals) ? 0 : pop.maxid - pop.minid + 1
        id_map, inds, minid = zeros(Int32, map_size), pop.individuals, pop.minid
        pop.id_map = id_map

        Threads.@threads for i in eachindex(inds)
            @inbounds id_map[inds[i].id - minid + 1] = i
        end
    end
    
    @doc """
        Population(individuals::Vector{Individual})

    Creates a `Population` object from a vector of `Individual`s that belong to no other population's settings. To keep
    some of a population, filter both `dataframe(pop)` and `memberships(pop)` to the kept ids and pass them to `Population(df; memberships)`.
    """
    function Population(individuals::Vector{Individual})
        # Create the Population object
        pop = new(individuals, Dict("populationfile" => "Not available."), -1, -1, -1, Int32[], ActivityPlanStore())
        _set_id_range_and_maxage!(pop)
        make_id_map!(pop)
        return pop
    end

    
    @doc """
        Population(df::DataFrame)

    Creates a `Population` object from a `DataFrame` where each row corresponds to one individual.
    The dataframe column names must correspond to the fieldnames of the `Individual` struct.
    `id` (Int32), `age` (Int8), and `sex` (Int8) are required columns. Everything else is optional.
    Settings beyond each type's primary come from `memberships`, a table (see `memberships`) or
    the path to a CSV file holding one.
    """
    function Population(df::DataFrame; ind_extension = nothing, memberships = nothing)

        # Intersect DataFrame columns with base Individual field names
        base_cols = Tuple(intersect(individual_base_fieldnames(), propertynames(df)))
        base_data = NamedTuple{base_cols}(Tuple(df[!, c] for c in base_cols))

        # Dispatch to the appropriate builder based on the extension mode
        inds = if ind_extension isa DataFrame
            # Separate extension DataFrame joined by individual ID
            assert_no_core_collision(c for c in propertynames(ind_extension) if c !== :id)
            pop_ids = [Int32(df[i, :id]) for i in 1:nrow(df)]
            _build_individuals_from_ext_df(base_data, pop_ids, ind_extension, nrow(df))
        elseif ind_extension isa AbstractVector{Symbol} && !isempty(ind_extension)
            # Explicit column names from the population DataFrame
            assert_no_core_collision(ind_extension)
            cols = Tuple(c for c in ind_extension if c ∈ propertynames(df))
            missing_cols = filter(c -> c ∉ propertynames(df), ind_extension)
            isempty(missing_cols) || @warn "ind_extension columns not found in population data: $missing_cols"
            isempty(cols) ? _build_individuals(base_data, nrow(df)) :
                            _build_individuals_auto_extension(base_data, df, cols, nrow(df))
        elseif !isnothing(ind_extension) && !(ind_extension isa AbstractVector)
            # validate the produced extension's field names against core fields
            inds = _build_individuals_with_factory(base_data, nrow(df), ind_extension)
            if !isempty(inds) && inds[1].extensions !== nothing
                ext = inds[1].extensions
                ext_fields = ext isa AutoExtension ? fieldnames(fieldtype(typeof(ext), :data)) : fieldnames(typeof(ext))
                assert_no_core_collision(ext_fields)
            end
            inds
        else
            # No extensions — extra columns in the DataFrame are ignored
            _build_individuals(base_data, nrow(df))
        end

        pop = Population(inds)
        build_plans!(pop, df, _membership_table(memberships))
        pop.params["populationfile"] = "Not available."
        return(pop)
    end

    @doc """
        Population(path::String)

    Creates a `Population` object from a CSV- or JLD2 file (path). Settings beyond each type's
    primary come from `memberships`, a table or the path to a CSV file holding one; a JLD2
    file may instead carry the table under its `"memberships"` key.
    """
    function Population(path::String; ind_extension = nothing, memberships = nothing)
        file_ext = split(path, ".")[end]

        if file_ext == "csv"
            _printinfo("\u2514 Loading population data from $(basename(path))")
            # read dataframe from CSV and pass it to df constructor
            pop = Population(CSV.File(path) |> DataFrame; ind_extension = ind_extension, memberships = memberships)

        elseif file_ext == "jld2"
            _printinfo("\u2514 Loading population data from $(basename(path))")
            # an explicit table wins over the one the file carries
            table = memberships === nothing ? _jld2_memberships(path) : memberships
            # read dataframe from JLD2 object ("data"-field) and pass it to df constructor
            pop = Population(load(path, "data"); ind_extension = ind_extension, memberships = table)

        else
            error("File Extension .$file_ext is not supported")
        end

        pop.params["populationfile"] = path
        return pop
    end

    @doc """
        Population(; n::Int64 = 100_000, avg_household_size::Real = 3.0, avg_office_size::Real = 5.0, avg_school_size::Real = 100.0)

    Creates a `Population` object without an explicit data source and randomly generates the individuals.
    
    # Parameters

    - `n::Int64 = 100_000` *(optional)*: Number of individuals in the population (default = `100_000`)
    - `avg_household_size::Real = 3.0` *(optional)*: Average size of households (default = `3`)
    - `avg_office_size::Real = 5.0` *(optional)*: Average size of offices (default = `5`)
    - `avg_school_size::Real = 100.0` *(optional)*: Average size of schools (default = `100`)
    - `empty::Bool = false` *(optional)*: If true, overrides all other arguments and returns a completely empty population object
    """
    function Population(;
        n::Int64 = 100_000,
        avg_household_size::Real = 3.0,
        avg_office_size::Real = 5.0,
        avg_school_size::Real = 100.0,
        rng::Xoshiro = Xoshiro(),
        empty::Bool = false,
        ind_extension = nothing)

        # if "empty" keyword is passed, generate an empty population object
        if empty
            return new(Individual[], Dict("populationfile" => "Not available."), -1, -1, -1, Int32[], ActivityPlanStore())
        end

        # exception handling
        n <= 0 ? throw(ArgumentError("The number of individuals must be a positive integer")) : nothing
        avg_household_size <= 0 ? throw(ArgumentError("The average household size must be a positive number")) : nothing
        avg_household_size > n ? throw(ArgumentError("The average household size cannot be larger than the population (n)")) : nothing
        avg_office_size <= 0 ? throw(ArgumentError("The average office size must be a positive number")) : nothing
        avg_office_size > n ? throw(ArgumentError("The average office size cannot be larger than the population (n)")) : nothing
        avg_school_size <= 0 ? throw(ArgumentError("The average school size must be a positive number")) : nothing
        avg_school_size > n ? throw(ArgumentError("The average school size cannot be larger than the population (n)")) : nothing

        # load raw contact matrix to determine the number of age groups dynamically
        contacts_raw = DataFrame(CSV.File(dirname(dirname(pathof(GEMS))) * "/data/contact_matrix_data_home.csv"))
        n_age_groups = Int(sqrt(nrow(contacts_raw)))

        # reshape into the correct matrix size, explicitly casting to Float64 for type stability
        contacts = reshape(Vector{Float64}(contacts_raw.contacts), (n_age_groups, n_age_groups))

        # helper functions
        group_to_age(g) = 5 * (g-1) + gems_rand(rng, 0:4)
        age_to_group(a) = min(n_age_groups, (a ÷ 5) + 1)

        # GENERATE ONE INDEX INDIVIDUAL FOR EACH HOUSEHOLD BASED ON DEMOGRAPHIC DATA
        # get age-weights from census population data
        weights = DataFrame(CSV.File(dirname(dirname(pathof(GEMS))) * "/data/population_by_age.csv", header = false)) |>
            x -> hcat(x, (y -> parse(Int, replace(y, "." => ""))).(x.Column2)) |>
            x -> rename!(x, :x1 => :cnt) |>
            x -> transform(x, :cnt => ByRow(c -> c / sum(x.cnt)) => :weight) |>
            x -> x.weight

        # calculate weight of age-groups (in same intervals as contact data)
        weighted_groups = DataFrame(
                weight = weights,
                group = age_to_group.(collect(1:length(weights)))) |>
                x -> groupby(x, :group) |>
                x -> combine(x, :weight => sum => :weight)

        # number of households
        n_households = Int64(ceil(n / avg_household_size))

        # typed column vectors, so the loops below are type-stable
        id_col = Int32.(1:n)
        sex_col = Int8.(gems_rand(rng, 1:2, n))
        
        age_col = fill(Int8(-1), n)
        age_col[1:n_households] .= Int8.(gems_rand(rng, Categorical(weights), n_households))

        hh_col = fill(Int32(-1), n)
        hh_col[1:n_households] .= Int32.(1:n_households)
        
        sch_col = fill(Int32(-1), n)
        off_col = fill(Int32(-1), n)

        # ASSIGN INDIVIDUALS TO HOUSEHOLDS BASED ON INDEX PERSON AND CONTACT STRUCTURES
        # weight contact matrix by size of age groups
        for col in axes(contacts, 2)
            contacts[:, col] = contacts[:, col] .* weighted_groups.weight
        end

        # normalize contacts column-wise
        for col in axes(contacts, 2)
            contacts[:, col] = contacts[:, col] ./ sum(contacts[:, col])
        end

        # pre-calculate categorical distributions for age groups
        contact_dists = [Categorical(Vector(contacts[:, i])) for i in axes(contacts, 2)]

        # iterate using the strongly-typed raw arrays instead of DataFrame columns
        for i in (n_households+1):n
            # sample household to place individual into
            hh_id = gems_rand(rng, 1:n_households)

            # store household
            hh_col[i] = hh_id

            # sample age for new individual based on index individual age
            group_idx = age_to_group(age_col[hh_id])
            age_col[i] = group_to_age(gems_rand(rng, contact_dists[group_idx]))
        end

        # number of people
        isstudent(age) = 6 <= age <= 16
        isworker(age) = 17 <= age <= 67
        n_students = count(isstudent, age_col)
        n_workers = count(isworker, age_col)

        # number of other settings
        n_schools = Int64(ceil(n_students / avg_school_size))
        n_offices = Int64(ceil(n_workers / avg_office_size))

        # assign other settings using raw arrays
        # create set of thread-safe RNGs, seeded from the main RNG
        thread_rngs = [Xoshiro(gems_rand(rng, UInt64)) for _ in 1:Threads.maxthreadid()]
        Threads.@threads :static for i in 1:n
            local_rng = thread_rngs[Threads.threadid()]
            isstudent(age_col[i]) ? sch_col[i] = Int32(gems_rand(local_rng, 1:n_schools)) : nothing
            isworker(age_col[i]) ? off_col[i] = Int32(gems_rand(local_rng, 1:n_offices)) : nothing
        end

        # make sure all IDs start at 1 and are consecutive
        unique_off_ids = unique(off_col) |> x -> x[x .> 0] |> sort
        unique_sch_ids = unique(sch_col) |> x -> x[x .> 0] |> sort

        # create dictionary maps
        off_dict = Dict{Int32, Int32}(id => Int32(i) for (i, id) in enumerate(unique_off_ids))
        off_dict[Int32(-1)] = Int32(-1)
        
        sch_dict = Dict{Int32, Int32}(id => Int32(i) for (i, id) in enumerate(unique_sch_ids))
        sch_dict[Int32(-1)] = Int32(-1)

        # map IDs using dictionaries
        off_col .= getindex.(Ref(off_dict), off_col)
        sch_col .= getindex.(Ref(sch_dict), sch_col)

        # build the DataFrame from the finished columns
        df = DataFrame(
            id = id_col,
            age = age_col,
            sex = sex_col,
            household = hh_col,
            schoolclass = sch_col,
            office = off_col
        )

        # build population from dataframe
        pop = Population(df; ind_extension = ind_extension)
        pop.params["n"] = n
        pop.params["avg_household_size"] = avg_household_size
        pop.params["avg_office_size"] = avg_office_size
        pop.params["avg_school_size"] = avg_school_size
        return pop
    end
end

###
### INDIVIDUAL BUILDER HELPERS
###

"""
    _build_individuals(base_data, n)

Creates `n` baseline `Individual` instances (no extensions) in parallel from the provided column data.
"""
function _build_individuals(base_data, n)
    inds = Vector{Individual}(undef, n)
    Threads.@threads for i in eachindex(inds)
        @inbounds inds[i] = Individual(; map(col -> col[i], base_data)...)
    end
    return(inds)
end

"""
    _build_individuals_auto_extension(base_data, df, extra_cols, n)

Creates `n` `Individual` instances in parallel whose boxed `extensions` hold an
`AutoExtension` wrapping a NamedTuple of the extra DataFrame columns not present in the base
`Individual` field set.
"""
function _build_individuals_auto_extension(base_data, df, extra_cols, n)
    ext_data = NamedTuple{extra_cols}(Tuple(df[!, c] for c in extra_cols))
    inds = Vector{Individual}(undef, n)
    Threads.@threads for i in eachindex(inds)
        ext = AutoExtension(NamedTuple{extra_cols}(map(col -> col[i], ext_data)))
        @inbounds inds[i] = Individual(; map(col -> col[i], base_data)..., extensions = ext)
    end
    return(inds)
end

"""
    _build_individuals_with_factory(base_data, n, extension)

Creates `n` `Individual` instances in parallel using `extension(ind)` to produce each
individual's boxed extension value.
"""
function _build_individuals_with_factory(base_data, n, extension::F) where {F}
    inds = Vector{Individual}(undef, n)
    Threads.@threads for i in eachindex(inds)
        kw = map(col -> col[i], base_data)
        @inbounds inds[i] = Individual(; kw..., extensions = extension(Individual(; kw...)))
    end
    return(inds)
end

"""
    _build_individuals_from_ext_df(base_data, pop_ids, ext_df, n)

Creates `n` `Individual` instances whose boxed `extensions` hold an `AutoExtension` built by
joining `ext_df` to the population by `id`. Missing individuals receive zero-filled extension
values; a warning is issued if any IDs are absent from the extension DataFrame.
"""
function _build_individuals_from_ext_df(base_data, pop_ids, ext_df, n)
    ext_cols = Tuple(c for c in propertynames(ext_df) if c !== :id)
    id_to_row = Dict{Int32, Int}(Int32(ext_df[i, :id]) => i for i in 1:nrow(ext_df))

    # Warn once if any population IDs are absent from the extension DataFrame
    missing_ids = [id for id in pop_ids if !haskey(id_to_row, id)]
    if !isempty(missing_ids)
        @warn "$(length(missing_ids)) individual(s) not found in ind_extension DataFrame; extension fields filled with zero."
    end

    inds = Vector{Individual}(undef, n)
    Threads.@threads for i in eachindex(inds)
        row_idx = get(id_to_row, pop_ids[i], nothing)
        nt = isnothing(row_idx) ?
            NamedTuple{ext_cols}(map(c -> zero(eltype(ext_df[!, c])), ext_cols)) :
            NamedTuple{ext_cols}(map(c -> ext_df[row_idx, c], ext_cols))
        base_kw = map(col -> col[i], base_data)
        @inbounds inds[i] = Individual(; base_kw..., extensions = AutoExtension(nt))
    end
    return(inds)
end

# Sets `maxage`, `minid` and `maxid` in one threaded pass; throws `_check_unplanned`'s error for the first planned individual.
function _set_id_range_and_maxage!(pop::Population)
    inds = individuals(pop)
    isempty(inds) && return pop
    chunks = _thread_chunks(eachindex(inds))
    per_chunk = Vector{@NamedTuple{planned::Int, maxage::Int8, minid::Int32, maxid::Int32}}(undef, length(chunks))
    Threads.@threads for c in eachindex(chunks)
        per_chunk[c] = _chunk_id_range_and_maxage(inds, chunks[c])
    end
    # thrown here, so the error is not wrapped in a TaskFailedException
    for s in per_chunk
        s.planned == 0 || _check_unplanned(inds[s.planned])
    end
    pop.maxage = maximum(s -> s.maxage, per_chunk)
    pop.minid = minimum(s -> s.minid, per_chunk)
    pop.maxid = maximum(s -> s.maxid, per_chunk)
    return pop
end

# The first planned individual's index in `r` (0 for none), and the largest age and id range of the others before it.
function _chunk_id_range_and_maxage(inds::Vector{Individual}, r::UnitRange{Int})
    maxage, minid, maxid = Int8(-1), typemax(Int32), typemin(Int32)
    for i in r
        ind = inds[i]
        plan_length(ind) == 0 || return (; planned = i, maxage, minid, maxid)
        maxage = max(maxage, age(ind))
        minid = min(minid, id(ind))
        maxid = max(maxid, id(ind))
    end
    return (; planned = 0, maxage, minid, maxid)
end

###
### MEMBERSHIP TABLE HELPERS
###

# A constructor's `memberships` argument as a table: a path is read as CSV, like the population.
_membership_table(::Nothing) = nothing
_membership_table(table::DataFrame) = table
function _membership_table(path::AbstractString)
    _printinfo("└ Loading memberships from $(basename(path))")
    return CSV.File(path) |> DataFrame
end

# The membership table a population JLD2 carries under its own key, or `nothing`.
_jld2_memberships(path::AbstractString) =
    jldopen(f -> haskey(f, "memberships") ? f["memberships"] : nothing, path, "r")

"""
    count(f, population::Population)

Counts the occurences where the boolean expression `f`
returns true when applied to an individual in the population.

# Example
`count(x -> age(x) < 20, pop)` returns the number of individuals
in the population model `pop` who are younger than 20 years.
"""
Base.count(f, population::Population) = count(f, population |> individuals)

"""
    each!(f, population::Population)

Applies function `f` to all individuals in the population.

# Example
`each!(i -> i.age = i.age + 1, pop)` lets all individuals
in the populaiton `pop` age by one year.
"""
each!(f, population::Population) = for i in population |> individuals f(i) end

"""
    first(population::Population)

Returns the first individual of the internal vector.
"""
Base.first(population::Population) = population |> individuals |> first

### INTERFACE
"""
    add!(population::Population, individual::Individual)

Appends an individual that belongs to no other population's settings.
"""
function add!(population::Population, individual::Individual)
    _check_unplanned(individual)
    push!(population.individuals, individual)
end

# Throws if `individual` holds plan entries, which point into another population's store.
_check_unplanned(individual::Individual) = plan_length(individual) == 0 || throw(ArgumentError(
    "individual $(id(individual)) belongs to settings of another population; to keep some of a population, " *
    "pass `dataframe(pop)` and `memberships(pop)`, filtered to the kept ids, to `Population(df; memberships)`"))

"""
    remove!(population::Population, individual::Individual)

Removes an individual from a population. Deprecated: it leaves the id map, plans and settings as they were.
"""
function remove!(population::Population, individual::Individual)
    Base.depwarn("`remove!(::Population, ::Individual)` is deprecated; build a new population from the kept rows of `dataframe(pop)` and `memberships(pop)`.", :remove!)
    setdiff!(population.individuals, [individual])
end

"""
    individuals(population::Population)

Return the individuals associated with the population.
"""
function individuals(population::Population)::Vector{Individual}
    population.individuals
end

"""
    maxage(population::Population)

Returns the maximum age of any individual in the population
"""
function maxage(population::Population)::Int8
    if population.maxage >= 0
        return(population.maxage)
    end

    mx = Int8(-1)
    for i in population |> individuals
        if age(i) > mx
            mx = age(i)
        end
    end

    population.maxage = mx
    return(mx)
end

"""
    populationfile(population::Population)

Returns the population file that was used to generate this population.
"""
function populationfile(population::Population)
    return(population.params["populationfile"])
end

"""
    params(population::Population)

Returns the parameters that were used to generate this population.
"""
function params(population::Population)
    return(population.params)
end

"""
    num_of_infected(individuals::AbstractVector{Individual})

Takes a vector of individuals and returns the number of infected individuals.
"""
function num_of_infected(individuals::AbstractVector{Individual})
    return count(infected, individuals)
end

"""
    num_of_infected(population::Population)

Returns the number of infected individuals in a given population.
"""
function num_of_infected(population::Population)
    return num_of_infected(population |> individuals)
end

"""
    num_of_infected(individuals::AbstractVector{Individual}, pathogen_id::Int8)

Returns the number of individuals currently infected with the given `pathogen_id`.
Uses the per-individual `active_pathogens_mask.
"""
function num_of_infected(individuals::AbstractVector{Individual}, pathogen_id::Int8)
    mask = UInt32(1) << (pathogen_id - 1)
    return count(ind -> (ind.active_pathogens_mask & mask) != 0, individuals)
end

"""
    num_of_infected(population::Population, pathogen_id::Int8)

Returns the number of individuals currently infected with the given `pathogen_id`.
Uses the per-individual `active_pathogens_mask`.
"""
function num_of_infected(population::Population, pathogen_id::Int8)
    mask = UInt32(1) << (pathogen_id - 1)
    return count(ind -> (ind.active_pathogens_mask & mask) != 0, population.individuals)
end

"""
    issubset(individuals_a::Vector{Individual}, individuals_b::Vector{Individual})

Checks whether a vector of individuals A is a subset of individuals B based on the individual's IDs.
Does only work if all individuals have unique IDs.
"""
function Base.issubset(individuals_a::Vector{Individual}, individuals_b::Vector{Individual})
    return(
        Base.issubset(
            map(x -> id(x), individuals_a) |> sort,
            map(x -> id(x), individuals_b) |> sort
        )
    )
end

"""
    size(population::Population)

Returns the number of individuals in a given population.
"""
function Base.size(population::Population)::Int64
    return length(population.individuals)
end

"""
    dataframe(population::Population)

Returns a `DataFrame` representing the given population. If the population carries
individual extensions (i.e. the individuals' boxed `extensions` are not `nothing`), the
extension fields are appended as additional columns after the base columns. The extension
schema is taken from the first individual that has extensions (populations are assumed
homogeneous).

# Returns

- `DataFrame` with the following columns:

| Name                    | Type    | Description                              |
| :---------------------- | :------ | :--------------------------------------- |
| `id`                    | `Int32` | Individual id                            |
| `sex`                   | `Int8`  | Individual sex                           |
| `age`                   | `Int8`  | Individual age                           |
| `education`             | `Int8`  | Individual education level               |
| `occupation`            | `Int16` | Individual occupation group              |
| `household`             | `Int32` | Individual associated household          |
| `office`                | `Int32` | Individual associated office             |
| `schoolclass`           | `Int32` | Individual associated school class       |
| `municipality`          | `Int32` | Individual associated municipality       |
| `<extension fields>`    | (varies)| Any fields stored in `Individual.extensions`, appended dynamically |

The membership columns hold each individual's primary setting of that type, read from the
activity plans; further settings of a type are not included.
"""
function dataframe(population::Population)

    inds = individuals(population)
    df = DataFrame(_population_columns(inds, activity_plans(population)); copycols = false)

    ext_idx = findfirst(ind -> ind.extensions !== nothing, inds)
    if ext_idx !== nothing
        ext = inds[ext_idx].extensions
        ext_fields = ext isa AutoExtension ? fieldnames(fieldtype(typeof(ext), :data)) : fieldnames(typeof(ext))
        for f in ext_fields
            df[!, f] = map(ind -> getproperty(ind, f), inds)
        end
    end

    return df
end

# The columns of `dataframe(population)`, filled in one pass so each individual is loaded once.
function _population_columns(inds::Vector{Individual}, plans)
    n = length(inds)
    cols = (id = Vector{Int32}(undef, n), sex = Vector{Int8}(undef, n), age = Vector{Int8}(undef, n),
        education = Vector{Int8}(undef, n), occupation = Vector{Int16}(undef, n),
        household = Vector{Int32}(undef, n), office = Vector{Int32}(undef, n),
        schoolclass = Vector{Int32}(undef, n), municipality = Vector{Int32}(undef, n))
    Threads.@threads for k in eachindex(inds)
        ind = inds[k]
        cols.id[k] = id(ind)
        cols.sex[k] = sex(ind)
        cols.age[k] = age(ind)
        cols.education[k] = education(ind)
        cols.occupation[k] = occupation(ind)
        cols.household[k] = setting_id(ind, Household, plans)
        cols.office[k] = setting_id(ind, Office, plans)
        cols.schoolclass[k] = setting_id(ind, SchoolClass, plans)
        cols.municipality[k] = setting_id(ind, Municipality, plans)
    end
    return cols
end

"""
    save(population::Population, path::AbstractString; membershipsfile::Union{Nothing, AbstractString} = nothing)

Saves the given population as a CSV-file at `path`, and its settings beyond each type's primary
(see `memberships`) as a CSV-file at `membershipsfile`. Throws if the population holds such
settings but no `membershipsfile` is given, rather than lose them.
"""
function save(population::Population, path::AbstractString; membershipsfile::Union{Nothing, AbstractString} = nothing)
    table = memberships(population)
    membershipsfile === nothing && nrow(table) > 0 && throw(ArgumentError(
        "the population holds settings beyond each type's primary; pass `membershipsfile` to save them"))
    result = CSV.write(path, dataframe(population))
    membershipsfile === nothing || CSV.write(membershipsfile, table)
    return result
end

"""
    get_individual_by_id(population::Population, ind::Int32)

Returns an individual contained in the `Population` selected by its `id`.

"""
function get_individual_by_id(population::Population, ind::Int32)
    # compute index with offset
    idx = ind - population.minid + 1
    
    if 1 <= idx <= length(population.id_map)
        arr_idx = population.id_map[idx]
        if arr_idx > 0
            @inbounds return population.individuals[arr_idx]
        end
    end
    
    return nothing
end

"""
    _individual_index(population::Population, id::Int32)

Returns the position of the individual with `id` in `individuals(population)`, or `0` if there is none.
"""
@inline function _individual_index(population::Population, id::Int32)::Int
    idx = id - population.minid + 1
    return 1 <= idx <= length(population.id_map) ? Int(@inbounds population.id_map[idx]) : 0
end

###
### PRINTING
###

function Base.show(io::IO, pop::Population)

    println(io, "Population(n = $(size(pop)))")
        
end
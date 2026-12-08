export min_individuals, avg_individuals, max_individuals, min_max_avg_individuals, incidence, individuals, individuals!, individuals_in_ags, ags
export geolocation, lat, lon, attending_members, is_open, open!, close!
export sample_individuals


### Setting access functions

"""
    isopen(setting::Setting)

Returns wether the setting is opened (contacts can occur) or not. Without considering its containers.
"""
function is_open(setting::Setting)::Bool
    return(setting.isopen)
end

# Calls `f` on every setting `stng` contains, at every level below it.
function _foreach_contained(f::F, stng::ContainerSetting, sim::Simulation) where {F}
    stngs = settings(sim, contains_type(typeof(stng)))
    for s in stng.contains
        c = stngs[s]
        f(c)
        c isa ContainerSetting && _foreach_contained(f, c, sim)
    end
    return nothing
end

"""
    get_open_contained!(stng::ContainerSetting, dct::Dict{DataType, Vector{Int32}}, sim::Simulation)

Recursively gets the contained settings of the setting `stng` and adds them to the dictionary `dct`
if the containing setting is open.

# Parameters

- `stng::ContainerSetting`: Setting that may contain more settings on lower levels
- `dct::Dict{DataType, Vector{Int32}}`: Dictionary that will be filed with the found settings
- `sim::Simulation`: Simulation object
"""
function get_open_contained!(stng::ContainerSetting, dct::Dict{DataType, Vector{Int32}}, sim::Simulation)
    if is_open(stng)
        if !haskey(dct, typeof(stng))
            dct[typeof(stng)] = [stng |> id]
        else
            push!(dct[typeof(stng)], stng |> id)
        end
        if stng.contains != DEFAULT_SETTING_ID
            stngs = settings(sim, contains_type(typeof(stng)))
            for s in stng.contains
                get_open_contained!(stngs[s], dct, sim)
            end
        end
    end
end

"""
    get_open_contained!(stng::IndividualSetting, dct::Dict{DataType, Vector{Int32}}, sim::Simulation)

Adds the individualsetting to the provided dictionary if it is open.

# Parameters

- `stng::IndividualSetting`: Lowest-level setting
- `dct::Dict{DataType, Vector{Int32}}`: Dictionary that will be filed with the found settings
- `sim::Simulation`: Simulation object
"""
function get_open_contained!(stng::IndividualSetting, dct::Dict{DataType, Vector{Int32}}, sim::Simulation)
    if is_open(stng)
        if !haskey(dct, typeof(stng))
            dct[typeof(stng)] = [stng |> id]
        else
            push!(dct[typeof(stng)], stng |> id)
        end
    end
end


"""
    get_containers!(stng::Setting, dct::Dict{DataType, Int32}, sim::Simulation)

Recursively gets the containers of the setting `stng` and adds them to the dictionary dct.

# Parameters

- `stng::Setting`: Setting to get upper-level settings for
- `dct::Dict{DataType, Vector{Int32}}`: Dictionary that will be filed with the found settings
- `sim::Simulation`: Simulation object
"""
function get_containers!(stng::Setting, dct::Dict{DataType, Int32}, sim::Simulation)::Nothing
    if hasproperty(stng, :contained)
        if stng.contained != DEFAULT_SETTING_ID
            P = contained_type(typeof(stng))
            dct[P] = stng.contained
            get_containers!(settings(sim, P)[stng.contained], dct, sim)
        end
    end
end

# Id of the setting of type `T` that contains `stng`, or `DEFAULT_SETTING_ID` if none does.
function _ancestor_id(stng::Setting, ::Type{T}, sim::Simulation)::Int32 where {T<:ContainerSetting}
    P = _parent_type(typeof(stng))
    (P === Nothing || stng.contained == DEFAULT_SETTING_ID) && return DEFAULT_SETTING_ID
    P === T && return stng.contained
    return _ancestor_id(settings(sim, P)[stng.contained], T, sim)
end

### Getting the individuals of a setting

"""
    individuals!(setting::IndividualSetting, indivs::Vector{Individual}, simulation::Simulation)

Appends the individuals associated with a given IndividualSetting to the provided `indivs` vector.

# Parameters

- `setting::IndividualSetting`: Setting to get the individuals from
- `indivs::Vector{Individual}`: List that will be appeneded with the setting's individuals
- `simulation::Simulation`: Simulation object
"""
function individuals!(indivs::Vector{Individual}, setting::IndividualSetting, simulation::Simulation)
    append!(indivs, setting |> individuals)
end

"""
    individuals!(setting::ContainerSetting, indivs::Vector{Individual}, simulation::Simulation)

Appends the individuals associated with a given ContainerSetting to the provided `indivs` vector by
recursively calling the `individuals!` function. 

# Parameters

- `setting::ContainerSetting`: Setting to get the individuals from
- `indivs::Vector{Individual}`: List that will be appeneded with the setting's individuals
- `simulation::Simulation`: Simulation object
"""
function individuals!(indivs::Vector{Individual}, setting::ContainerSetting, simulation::Simulation)
    stngs = settings(simulation, contains_type(typeof(setting)))
    for s in setting.contains
        individuals!(indivs, stngs[s], simulation)
    end
end

"""
    individuals(setting::IndividualSetting, simulation::Simulation)

Returns the individuals associated with a given IndividualSetting.
"""
function individuals(setting::IndividualSetting, simulation::Simulation)
    return setting |> individuals
end

"""
    individuals(setting::ContainerSetting, simulation::Simulation)

Returns the members of all settings the container holds, each once, in the order of its leaves.
"""
function individuals(setting::ContainerSetting, simulation::Simulation)
    indivs = Vector{Individual}()
    stngs = settings(simulation, contains_type(typeof(setting)))
    for s in setting.contains
        individuals!(indivs, stngs[s], simulation)
    end
    # someone in two of its leaves comes twice; a container without a pool has no count of them
    pool = _pool(setting)
    (pool === nothing || pool.repeats > 0) && unique!(indivs)
    return indivs
end


"""
    individuals_in_ags(simulation::Simulation, target::AGS)

Returns the individuals whose household lies in `target`, resolved by region level: a state
matches everything within it, a county everything within it, and a municipality matches
exactly. Filters over the population via each individual's household AGS.
"""
function individuals_in_ags(simulation::Simulation, target::AGS)
    inds = individuals(simulation)
    if is_state(target)
        return filter(i -> in_state(ags(household(i, simulation)), target), inds)
    elseif is_county(target)
        return filter(i -> in_county(ags(household(i, simulation)), target), inds)
    else
        return filter(i -> ags(household(i, simulation)) == target, inds)
    end
end


"""
    sample_individuals(individuals::AbstractVector{Individual}, n::Int64; rng::Xoshiro = Xoshiro())

Returns a subsample of a vector of `Individuals` of sample size `n`.
"""
function sample_individuals(individuals::AbstractVector{Individual}, n::Int64; rng::Xoshiro = Xoshiro())
    if n >= length(individuals)
        return individuals
    else
        return gems_sample(rng, individuals, n, replace = false)
    end
end


"""
    sample_individuals(setting::IndividualSetting, n::Int64; rng::Xoshiro = Xoshiro())

Returns a subsample of the setting's `Individuals` of sample size `n`.
"""
sample_individuals(setting::IndividualSetting, n::Int64; rng::Xoshiro = Xoshiro()) = sample_individuals(setting |> individuals, n, rng=rng)


"""
    sample_individuals!(buffer::Vector{Individual}, individuals::AbstractVector{Individual}, n::Int64; rng::Xoshiro = Xoshiro())

In-place variant of `sample_individuals` that writes the subsample of size `n` into `buffer`
(resized accordingly) instead of allocating a new vector. Copies all individuals if
`n >= length(individuals)`. Returns `buffer`.
"""
function sample_individuals!(buffer::Vector{Individual}, individuals::AbstractVector{Individual}, n::Int64; rng::Xoshiro = Xoshiro())
    if n >= length(individuals)
        resize!(buffer, length(individuals))
        copyto!(buffer, individuals)
    else
        resize!(buffer, n)
        gems_sample!(rng, individuals, buffer, replace = false)
    end
    return buffer
end


"""
    attending_members!(indivs::Vector{Individual}, setting::Setting, simulation::Simulation)

Appends the members who attend `setting` today: in settings open at every level, alive, not kept
away (`can_be_contacted`) and with an effective scale above 0. Someone in two leaves below a container
is appended once.
"""
function attending_members!(indivs::Vector{Individual}, setting::Setting, simulation::Simulation)
    found = _append_attending!(Individual[], setting, setting, simulation)
    setting isa ContainerSetting && unique!(found)
    return append!(indivs, found)
end

"""
    attending_members(setting::Setting, simulation::Simulation)

Returns the members who attend `setting` today, as `attending_members!` collects them.
"""
attending_members(setting::Setting, simulation::Simulation) = attending_members!(Individual[], setting, simulation)

# Walks the leaves below `s`, skipping closed settings; `top` is the setting asked about.
function _append_attending!(indivs::Vector{Individual}, s::IndividualSetting, top::Setting, simulation::Simulation)
    is_open(s) || return indivs
    plans, cntnr = activity_plans(simulation), settingscontainer(simulation)
    for m in view(individuals(s), 1:_alive(s))
        can_be_contacted(m, top) && _membership_scale(plans, m, s, cntnr) > 0 && push!(indivs, m)
    end
    return indivs
end

function _append_attending!(indivs::Vector{Individual}, c::ContainerSetting, top::Setting, simulation::Simulation)
    is_open(c) || return indivs
    stngs = settings(simulation, contains_type(typeof(c)))
    for k in c.contains
        _append_attending!(indivs, stngs[k], top, simulation)
    end
    return indivs
end


"""
    ags(stng::Setting)
Get the statically computed ags of any Setting.
"""
function ags(stng::Setting)::AGS
    return stng.ags
end

"""
    precompute_ags!(sim::Simulation)
Precomputes and statically assigns the AGS field for all ContainerSettings
"""
function precompute_ags!(sim::Simulation)
    cntnr = settingscontainer(sim)
    # children first, so each container copies a finished AGS
    types = sort!([st for st in settingtypes(cntnr) if st <: ContainerSetting], by = _container_depth)
    for st in types
        _precompute_ags!(get(cntnr, st), get(cntnr, contains_type(st)))
    end
end

# Sets each container's AGS to its first child's, or to the empty AGS without children; a function barrier.
function _precompute_ags!(containers::Vector{C}, children::Vector) where {C<:ContainerSetting}
    Threads.@threads for c in containers
        c.ags = isempty(c.contains) ? AGS() : children[first(c.contains)].ags
    end
    return nothing
end


"""
    lat(stng::Geolocated)

Returns latitude of geolocated setting.
"""
lat(stng::Geolocated) = stng.lat

"""
    lon(stng::Geolocated)

Returns longitude of geolocated setting.
"""
lon(stng::Geolocated) = stng.lon

"""
    geolocation(stng::ContainerSetting, sim::Simulation)

Get the location of a ContainerSetting by getting the location of the first contained setting.
"""
function geolocation(stng::ContainerSetting, sim::Simulation)::Vector{Float32}
    stngs = settings(sim, contains_type(typeof(stng)))
    return geolocation(stngs[stng |> contains |> Base.first], sim)
end

"""
    geolocation(stng::IndividualSetting, sim::Simulation)

Get the location of a IndividualSetting. Fallback for non geolocated settings.
"""
function geolocation(stng::IndividualSetting, simulation::Simulation)::Vector{Float32}
    return [NaN32, NaN32]
end

"""
    geolocation(stng::IndividualSetting)

Get the location of a IndividualSetting. Fallback for non geolocated settings.
"""
function geolocation(stng::IndividualSetting)::Vector{Float32}
    return [NaN32, NaN32]
end

"""
    geolocation(stng::IndividualSetting, sim::Simulation)

Get the location of a IndividualSetting.
"""
function geolocation(stng::Geolocated, simulation::Simulation)::Vector{Float32}
    return [stng.lon, stng.lat]
end

"""
    geolocation(stng::IndividualSetting)

Get the location of a IndividualSetting.
"""
function geolocation(stng::Geolocated)::Vector{Float32}
    return [stng.lon, stng.lat]
end

"""
    size(setting::ContainerSetting, simulation::Simulation)

Returns the sum of the sizes of all contained settings.
"""
function Base.size(setting::ContainerSetting, simulation::Simulation)::Int
    total_size = 0
    stngs = settings(simulation, contains_type(typeof(setting)))
    for s_id in setting.contains
        contained_setting = stngs[s_id]
        total_size += size(contained_setting, simulation)
    end
    return total_size
end

function Base.size(setting::IndividualSetting, simulation::Simulation)::Int
    return length(individuals(setting, simulation))
end

"""
    min_individuals(stngs::Vector{<:Setting}, simulation::Simulation)

Returns the minimum number of individuals across all provided settings.
"""
function min_individuals(stngs::Vector{<:Setting}, simulation::Simulation)
    min = nothing

    for s in stngs
        cnt = length(individuals(s, simulation))
        if isnothing(min)
            min = cnt
        elseif cnt < min
            min = cnt 
        end
    end

    return(min)
end


"""
    max_individuals(stngs::Vector{<:Setting}, simulation::Simulation)

Returns the maximum number of individuals across all provided settings.
"""
function max_individuals(stngs::Vector{<:Setting}, simulation::Simulation)
    max = nothing

    for s in stngs
        cnt = length(individuals(s, simulation))
        if isnothing(max)
            max = cnt
        elseif cnt > max
            max = cnt 
        end
    end

    return(max)
end


"""
    avg_individuals(stngs::Vector{<:Setting}, simulation::Simulation)

Returns the average number of individuals across all provided settings.
"""
function avg_individuals(stngs::Vector{<:Setting}, simulation::Simulation)
    cnt = length(stngs)

    if cnt <= 0
        return(nothing)
    end

    total = 0
    for s in stngs
        total += length(individuals(s, simulation))
    end

    return(total/cnt)
end

"""
    min_max_avg_individuals(stngs::Vector{<:Setting}, simulation::Simulation)

Returns a three-way tuple with `(minimum, maximum, mean)` number of individuals associated with 
a setting in the provided `stngs` vector.
"""
function min_max_avg_individuals(stngs::Vector{<:Setting}, simulation::Simulation)
    scnt = length(stngs)
    
    if scnt <= 0
        return (nothing, nothing, nothing)
    end

    min_val = typemax(Int)
    max_val = -1
    total = 0

    for s in stngs
        # counts the members without copying them
        cnt = size(s, simulation)

        total += cnt

        if cnt < min_val
            min_val = cnt 
        end
        if cnt > max_val
            max_val = cnt 
        end
    end

    return (min_val, max_val, total / scnt)
end

### Open and Closing Settings

"""
    open!(setting::Setting)

Opens the setting.
"""
function open!(setting::Setting)
    setting.isopen && return nothing
    setting.isopen = true
    pool = _pool(setting)
    if pool !== nothing
        _count_closed!(pool, setting, -1)
    end
    return nothing
end
"""
    open!(setting::ContainerSetting, simulation::Simulation)

Sets the setting and all settings contained by it as open.
"""
function open!(setting::ContainerSetting, simulation::Simulation)
    open!(setting)
    _foreach_contained(open!, setting, simulation)
end

"""
    open!(setting::IndividualSetting, simulation::Simulation)

Opens the setting.
"""
open!(setting::IndividualSetting, simulation::Simulation) = open!(setting)

"""
    close!(setting::Setting)

Closes the setting.
"""
function close!(setting::Setting)
    setting.isopen || return nothing
    setting.isopen = false
    pool = _pool(setting)
    if pool !== nothing
        _count_closed!(pool, setting, +1)
    end
    return nothing
end

"""
    close!(setting::ContainerSetting, simulation::Simulation)

Sets the setting and all settings contained by it as closed (not open).
"""
function close!(setting::ContainerSetting, simulation::Simulation)
    close!(setting)
    _foreach_contained(close!, setting, simulation)
end

"""
    close!(setting::IndividualSetting, simulation::Simulation)

Closes the setting.
"""
close!(setting::IndividualSetting, simulation::Simulation) = close!(setting)


### Setting modification functions

"""
    remove_empty_settings!(sim::Simulation)

Removes all settings that have no individuals associated with them.
In the end update all ids to ensure that they are still correspond to the
entry in the settings container. Throws once the settings are built into pools.
"""
function remove_empty_settings!(sim::Simulation)
    cntnr = settingscontainer(sim)
    # plan entries and pool layouts keep the old ids
    (isempty(cntnr.pools) && isempty(cntnr.flat_pools)) || throw(ArgumentError(
        "the settings are built already, and their members' plans name them by id; leave empty settings out of the population instead"))
    # Create a dictionary with the types as keys and the indices of the settings that should be removed as values
    rem_dict = Dict()

    # Iterate through the settings and add those that do not include individuals
    # As the individuals function goes through all contained settings, the deletion of
    # a container only occurs if all contained settings are empty as well. No dangling ids 
    # are therefore created.
    for (type, settinglist) in settings(sim)
        rem_dict[type] = []
        for (i, s) in enumerate(settinglist)
            if length(individuals(s, sim)) == 0
                push!(rem_dict[type], i)
                # its slots in a flat pool are stranded, for the next compaction to reclaim
                s isa FlatSetting && (s.flat_pool.dead += Int(s.cap))
            end
        end
    end

    # Delete all settings that have no individuals
    for (type, deleteats) in rem_dict
        deleteat!(get(settingscontainer(sim), type), deleteats)
    end

    # Update all ids
    new_setting_ids!(settingscontainer(sim))
end 

"""
    contact_sampling_method!(sim::Simulation, setting::Setting, csm::ContactSamplingMethod)

Sets the setting's `ContactSamplingMethod` and raises the simulation's contact rate bound for its type to match.
"""
function contact_sampling_method!(sim::Simulation, setting::Setting, csm::ContactSamplingMethod)
    _assign_contact_sampling_method!(setting, csm)
    cntnr = settingscontainer(sim)
    _raise_rate_bound!(cntnr, setting)
    # a setting outside the container has no stored method to restore
    t = setting_type_index(typeof(setting))
    t <= length(cntnr.type_methods_changed) && (cntnr.type_methods_changed[t] = true)
    return setting.contact_sampling_method
end

# Gives every setting of type `T` a copy of `csm` and makes it the method `reset!` restores.
function _set_type_contact_sampling_method!(sim::Simulation, ::Type{T}, csm::ContactSamplingMethod) where {T<:Setting}
    cntnr = settingscontainer(sim)
    t = setting_type_index(T)
    stored = deepcopy(csm)
    cntnr.type_methods[t] = stored
    cntnr.type_methods_changed[t] = false
    _set_contact_sampling_method!(settings(cntnr, T), stored, T)
    # every setting of the type now holds it, so its bound is exact
    cntnr.rate_bounds[t] = _ahead_rate_bound(csm)
    return nothing
end

# The method `reset!` gives settings of type `T`, or `nothing` if none is stored.
_stored_type_method(cntnr::SettingsContainer, ::Type{T}) where {T<:Setting} = cntnr.type_methods[setting_type_index(T)]

# Stores a copy of each type's method, which the constructor gave all settings of the type, for `reset!`.
function _store_type_methods!(cntnr::SettingsContainer)
    for (T, stngs) in cntnr.settings
        isempty(stngs) && continue
        csm = deepcopy(contact_sampling_method(first(stngs)))
        # drop what the copy cached about the first setting's members
        membership_changed!(csm, first(stngs))
        cntnr.type_methods[setting_type_index(T)] = csm
    end
    return nothing
end

# Gives the settings of each type whose method changed since the last `reset!` the stored one again.
function _restore_type_methods!(cntnr::SettingsContainer)
    for (t, changed) in enumerate(cntnr.type_methods_changed)
        csm = cntnr.type_methods[t]
        (changed && csm !== nothing) || continue
        T = setting_type_from_index(UInt8(t))
        _set_contact_sampling_method!(settings(cntnr, T), csm, T)
    end
    fill!(cntnr.type_methods_changed, false)
    return nothing
end


###
### SCALE BOUNDS
### Each setting keeps an upper bound on its members' scales: a leaf the largest among its
### members, a container the largest among its leaves, refreshed with its span.
###

@inline _scale_bound(s::T) where {T<:Setting} = hasfield(T, :scale_bound) ? s.scale_bound : 1.0f0

# Throws if `scale` is above 1 for a type without `scale_bound`, whose contact draws could not cover it.
function _check_scale_field(::Type{T}, scale::Real) where {T<:Setting}
    (scale <= 1 || hasfield(T, :scale_bound)) && return nothing
    throw(ArgumentError("$T has no `scale_bound` field, so its members cannot have scales above 1 (got $scale); " *
        "add `scale_bound::Float32 = 1` to the struct"))
end

# recounts a leaf's bound from its members
function _refresh_scale_bound!(plans::ActivityPlanStore, s::T) where {T<:IndividualSetting}
    hasfield(T, :scale_bound) || return nothing
    b = 1.0f0
    # deceased members draw no contacts, so their scales do not count
    for m in view(individuals(s), 1:_alive(s))
        m.plan_scaled || continue
        slot = plan_slot(plans, m, T, id(s))
        slot == 0 || (b = max(b, Float32(entry_scale(@inbounds plans.entries[slot]))))
    end
    return _set_scale_bound!(s, b)
end

# a pooled leaf's containers recount its new bound when its block is repacked; a raise reaches them at once, so a
# setting's bound covers its members also before the repack
function _set_scale_bound!(s::T, b::Float32) where {T<:IndividualSetting}
    (hasfield(T, :scale_bound) && s.scale_bound != b) || return nothing
    raised = b > s.scale_bound
    s.scale_bound = b
    pool = _pool(s)
    pool === nothing && return nothing
    _mark_dirty!(pool, s)
    raised && pool isa HierarchicalSettingPool && _raise_container_bounds!(pool, s, b)
    return nothing
end


###
### MEMBERSHIP MUTATION - SIMULATION CONVENIENCE
### The primitives take a `Population`; these are here because `Simulation` does not exist
### yet where they are defined.
###

"""
    add_member!(setting::IndividualSetting, individual::Individual, sim::Simulation; primary::Bool = false, scale::Real = 1.0)

Adds a member, taking the population from the simulation.
"""
add_member!(setting::IndividualSetting, individual::Individual, sim::Simulation; primary::Bool = false, scale::Real = 1.0) =
    add_member!(setting, individual, population(sim); primary = primary, scale = scale)

"""
    remove_member!(setting::IndividualSetting, individual::Individual, sim::Simulation)

Removes a member, taking the population from the simulation.
"""
remove_member!(setting::IndividualSetting, individual::Individual, sim::Simulation) =
    remove_member!(setting, individual, population(sim))

"""
    mark_deceased!(setting::IndividualSetting, individual::Individual, sim::Simulation)

Marks a member deceased, taking the population from the simulation.
"""
mark_deceased!(setting::IndividualSetting, individual::Individual, sim::Simulation) =
    mark_deceased!(setting, individual, population(sim))

"""
    set_primary!(sim::Simulation, individual::Individual, ::Type{T}, sid::Integer) where {T<:Setting}

Makes setting `sid` the individual's primary setting of type `T`, taking the population from
the simulation.
"""
set_primary!(sim::Simulation, individual::Individual, ::Type{T}, sid::Integer) where {T<:Setting} =
    set_primary!(population(sim), individual, T, sid)

"""
    set_scale!(sim::Simulation, individual::Individual, ::Type{T}, sid::Integer, scale::Real) where {T<:Setting}

Sets the scale of the individual's entry for setting `sid` of type `T`, and that setting's scale bound.
"""
function set_scale!(sim::Simulation, individual::Individual, ::Type{T}, sid::Integer, scale::Real) where {T<:Setting}
    plans = activity_plans(sim)
    _set_entry_scale!(plans, individual, T, sid, scale)
    s = settings(sim, T)[sid]
    e = plans.entries[plan_slot(plans, individual, T, Int32(sid))]
    stored = Float32(entry_scale(e))
    # a deceased member's scale does not count
    deceased = _is_deceased(s, member_index(e))
    # raising a scale can only raise the bound; lowering one may free it, so recount
    !deceased && stored >= _scale_bound(s) ? _set_scale_bound!(s, stored) : _refresh_scale_bound!(plans, s)
    return nothing
end

"""
    set_active!(sim::Simulation, individual::Individual, ::Type{T}, sid::Integer, active::Bool) where {T<:Setting}

Switches the individual's entry for setting `sid` of type `T` off, so it counts as scale 0, or back on at its
stored scale. Not thread-safe; call it serially, e.g. from a `stepmod`.
"""
function set_active!(sim::Simulation, individual::Individual, ::Type{T}, sid::Integer, active::Bool) where {T<:Setting}
    _holds_entries(T) || throw(ArgumentError("$T settings hold no members directly, so they take no plan entries"))
    plans = activity_plans(sim)
    slot = plan_slot(plans, individual, T, Int32(sid))
    slot == 0 && throw(ArgumentError("individual $(id(individual)) holds no entry for $T $sid"))
    entry_active!(plans, individual, slot, active)
    return nothing
end

"""
    set_active!(sim::Simulation, individual::Individual, ::Type{T}, active::Bool) where {T<:Setting}

Switches all of the individual's entries of type `T` off or on, and does nothing if it has none.
Not thread-safe; call it serially, e.g. from a `stepmod`.
"""
function set_active!(sim::Simulation, individual::Individual, ::Type{T}, active::Bool) where {T<:Setting}
    _holds_entries(T) || throw(ArgumentError("$T settings hold no members directly, so they take no plan entries"))
    plans = activity_plans(sim)
    for slot in plan_slots(plans, individual, T)
        entry_active!(plans, individual, slot, active)
    end
    return nothing
end

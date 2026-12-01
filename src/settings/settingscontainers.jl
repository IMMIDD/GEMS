###
### CONTAINER TYPE FOR ALL SETTINGS (TYPE DEFINITION & BASIC FUNCTIONALITY)
###
export SettingsContainer
export add!, get, setting, settings
export settingtypes, foreach_setting_vector, add_type!, add_types!
export municipalities, households, schoolclasses, schoolyears, schools, schoolcomplexes, offices, departments, workplaces, workplacesites 

"""
    SettingsContainer

A container structure for all settings.

# Fields
- `settings::Dict{DataType, Vector}`: A dictionary holding all known settings
    structured by type. Each value is a concretely-typed `Vector{T}` where `T` is the
    corresponding setting type; the dict value type is widened to `Vector` to allow this.
- `pools::Dict{DataType, HierarchicalSettingPool}`: Member storage of the hierarchies with containers, keyed by
    leaf type; filled by `build_pools!`.
"""
mutable struct SettingsContainer
    settings::Dict{DataType, Vector}
    # member storage for hierarchies that have containers, keyed by leaf type
    pools::Dict{DataType, HierarchicalSettingPool}
    # the pool the built settings of a type without containers share, keyed by that type
    flat_pools::Dict{DataType, FlatSettingPool}
    # per setting type index, at least the `contact_rate_bound` of each setting's method; Inf until scanned
    rate_bounds::Vector{Float64}
    # per setting type index, its rank among this container's types: built-ins by index, then the rest by name
    type_ranks::Vector{UInt8}
    # the indices of this container's types other than the built-ins, in rank order
    ranked_types::Vector{UInt8}
    # per setting type index, the char a custom type is logged with in this simulation
    type_chars::Vector{Char}
    # every log char of this container's types, as a string, mapped to the type's name
    type_names::Dict{String, String}
    # per setting type index, the method `reset!` gives the type's settings, without cached member data
    type_methods::Vector{Union{Nothing, ContactSamplingMethod}}
    # per setting type index, whether one of its settings got another method since the last `reset!`
    type_methods_changed::BitVector
end


###
### SettingsContainer
###

"""
    SettingsContainer()

Return a empty container object.
"""
function SettingsContainer()
    return SettingsContainer(Dict{DataType, Vector}(), Dict{DataType, HierarchicalSettingPool}(),
        Dict{DataType, FlatSettingPool}(), Float64[], UInt8[], UInt8[], Char[], _builtin_type_names(),
        Union{Nothing, ContactSamplingMethod}[], BitVector())
end


"""
    add_type!(container::SettingsContainer, settingtype::DataType)

Add a settingtype to the container if it is not yet included.
Creates a new concretely-typed vector for the provided type in the settings dictionary.
"""
function add_type!(container::SettingsContainer, settingtype::DataType)
    if settingtype <: Setting
        # an unscanned type falls back to sampling each visit
        t = Int(register_setting_type!(settingtype))
        length(container.rate_bounds) < t && append!(container.rate_bounds, fill(Inf, t - length(container.rate_bounds)))
        length(container.type_methods) < t && append!(container.type_methods, fill(nothing, t - length(container.type_methods)))
        length(container.type_methods_changed) < t && append!(container.type_methods_changed, falses(t - length(container.type_methods_changed)))
    end
    if !haskey(container.settings, settingtype)
        container.settings[settingtype] = Vector{settingtype}()
        if settingtype <: Setting
            settingtype in BUILTIN_SETTING_TYPES_SET || _add_type_char!(container, settingtype)
            _rank_types!(container)
        end
    end
end


"""
    BUILTIN_SETTING_TYPES

All built-in concrete setting types known to GEMS, grouped by social domain and ordered
leaf-to-root within each hierarchy:

- **General individual settings** (direct infection spread): `GlobalSetting`, `Household`,
  `Municipality`
- **School hierarchy** (leaf → root): `SchoolClass`, `SchoolYear`, `School`,
  `SchoolComplex`
- **Workplace hierarchy** (leaf → root): `Office`, `Department`, `Workplace`,
  `WorkplaceSite`

Used by `foreach_setting_vector` to call a function with a concretely-typed
`Vector{T}` for each type, enabling type-stable iteration without dynamic dispatch.
User-defined types registered via `add_type!` are not listed here; they are
handled by the dynamic fallback in `foreach_setting_vector`.
"""
const BUILTIN_SETTING_TYPES = (
    Household,
    SchoolClass, SchoolYear, School, SchoolComplex,
    Office, Department, Workplace, WorkplaceSite,
    Municipality, GlobalSetting
)

"""
    BUILTIN_SETTING_TYPES_SET

`Set{DataType}` of every type listed in `BUILTIN_SETTING_TYPES`.  Used for O(1)
membership testing in the extras loop of `foreach_setting_vector` to skip types
that have already been visited.
"""
const BUILTIN_SETTING_TYPES_SET = Set{DataType}(BUILTIN_SETTING_TYPES)

@inline _foreach_builtin(::F, ::SettingsContainer) where {F} = nothing
@inline function _foreach_builtin(f::F, c::SettingsContainer, ::Type{T}, rest::Type...) where {F, T<:Setting}
    haskey(c.settings, T) && f(c.settings[T]::Vector{T})
    _foreach_builtin(f, c, rest...)
end

"""
    foreach_setting_vector(f, container::SettingsContainer)

Call `f(vec)` for every setting vector in `container`.

For each type listed in `BUILTIN_SETTING_TYPES` that is present in `container`,
`f` receives a concretely-typed `Vector{T}` — the call is fully type-stable with no
dynamic dispatch.  Built-in types are visited in the order defined by
`BUILTIN_SETTING_TYPES` (domain-grouped, leaf-to-root within each hierarchy).

For any user-added types not in `BUILTIN_SETTING_TYPES` (registered via
`add_type!`), `f` receives a plain `Vector`; those callers remain on the dynamic
path, which is acceptable for extension types.
"""
@inline function foreach_setting_vector(f::F, c::SettingsContainer) where {F}
    _foreach_builtin(f, c, BUILTIN_SETTING_TYPES...)
    for (T, vec) in c.settings
        T in BUILTIN_SETTING_TYPES_SET && continue
        f(vec)
    end
end

"""
    add_types!(container::SettingsContainer, settingtypes::Vector{DataType})

Adds settingtypes to the container if they are not yet included. 
Calls the `add_type!` function for each settingtype in the vector.
"""
function add_types!(container::SettingsContainer, settingtype::Vector{DataType})
    for st in settingtype
        add_type!(container, st)
    end
end

"""
    add!(container::SettingsContainer, setting::Setting)

Add a setting to the container.
"""
function add!(container::SettingsContainer, setting::Setting)
    push!(container.settings[typeof(setting)], setting)
    _raise_rate_bound!(container, setting)
end

# Raises the contact rate bound of `setting`'s type to cover its method; only a scan lowers one.
function _raise_rate_bound!(container::SettingsContainer, setting::Setting)
    t = Int(setting_type_index(typeof(setting)))
    b = container.rate_bounds
    length(b) < t && append!(b, fill(Inf, t - length(b)))
    @inbounds b[t] = max(b[t], contact_rate_bound(contact_sampling_method(setting)))
    return nothing
end

# Sets each type's contact rate bound to the largest `contact_rate_bound` among its settings' methods.
# A type without settings stays Inf, so one added later without `add!` still falls back.
function _refresh_rate_bounds!(container::SettingsContainer)
    for T in settingtypes(container)
        T <: Setting || continue
        t = Int(setting_type_index(T))
        b = container.rate_bounds
        length(b) < t && append!(b, fill(Inf, t - length(b)))
        @inbounds b[t] = _max_rate_bound(settings(container, T))
    end
    return container
end

function _max_rate_bound(stngs::Vector{T}) where {T<:Setting}
    isempty(stngs) && return Inf
    bound = 0.0
    # settings of a type usually share one method object, so look each up once
    last_csm = nothing
    for s in stngs
        csm = contact_sampling_method(s)
        csm === last_csm && continue
        last_csm = csm
        bound = max(bound, contact_rate_bound(csm))
    end
    return bound
end

# The contact rate bound of setting type index `t`, Inf for a type the container does not know.
@inline _rate_bound(container::SettingsContainer, t::UInt8) =
    Int(t) <= length(container.rate_bounds) ? @inbounds(container.rate_bounds[t]) : Inf

"""
    get(container::SettingsContainer, type::DataType)

Returns all settings of the specified type and `[]` if The
setting container does not contain the type. Extends `Base.get`.
"""
function Base.get(container::SettingsContainer, type::DataType)
    if haskey(container.settings, type)
        return container.settings[type]
    else
        return Setting[]
    end
end

"""
    settings(container::SettingsContainer)

Returns a dictionary with all concrete setting types as keys and vectors of all known
settings as values.
"""
function settings(container::SettingsContainer)::Dict{DataType, Vector}
    return container.settings
end

"""
    settings(container::SettingsContainer, ::Type{T}) where {T<:Setting}

Type-stable accessor: returns `Vector{T}` for the given concrete setting type `T`.
Returns an empty `Vector{T}` when the type is not present in the container.
"""
function settings(container::SettingsContainer, ::Type{T}) where {T<:Setting}
    v = get(container.settings, T, nothing)
    v === nothing && return T[]
    return v::Vector{T}
end

"""
    setting(container::SettingsContainer, type::DataType, id::Int32)

Returns a particular setting of a particular type and ID.
"""
function setting(container::SettingsContainer, type::DataType, id::Int32)
    return get(container, type)[id]
end

"""
    settingtypes(container::SettingsContainer)

Returns all known setting types of the provided container.
"""
function settingtypes(container::SettingsContainer)
    return keys(container.settings)
end

"""
    settingtypes_sorted(container::SettingsContainer)

Returns all known setting types of the provided container.
"""
function settingtypes_sorted(container::SettingsContainer)
    return sort!(collect(keys(container.settings)), by = x -> string(x))
end


"""
    new_setting_ids!(cntnr::SettingsContainer, renaming_dict::Dict = Dict())

This function checks and updates the ids of settings in a `SettingsContainer` object 
to ensure that they are continuous and start from 1. If the ids are not continuous 
or do not start from 1, the function will generate a warning and update the ids accordingly.
This is then also used to update the contained and contains fields of the settings.

# Arguments
- `cntnr::SettingsContainer`: The `SettingsContainer` object containing the settings.
"""
function new_setting_ids!(cntnr::SettingsContainer, renaming_dict::Dict = Dict())
    # If the renaming_dict is empty, create a new one by checking the ids of all settingtypes and updating them if 
    # they are not continuous and start from 1
    if renaming_dict == Dict()
        for (settingtype, settinglist) in settings(cntnr)

            # Sort the vector of settings by ID
            sort!(settinglist, by = x -> x.id)

            # Check if the ids are continuous and start from 1
            if length(settinglist) != 0 && (settinglist |> Base.first |> id != 1 || settinglist |> Base.last |> id != length(settinglist))

                # Add a new dictionary to the renaming_dict for the settingtype at hand
                renaming_dict[settingtype] = Dict()

                # Iterate through the settings, update the ids accordingly and store the changes in the dictionary
                for (i, setting) in enumerate(settinglist)
                    renaming_dict[settingtype][setting.id] = i
                    setting.id = i
                end
            end
        end
    end

    # Iterate through all settingtypes and update the contained and contains fields of the settings
    for (settingtype, settinglist) in settings(cntnr)

        # Change the id of the container setting if there are settings of this type
        if length(settinglist) != 0 && hasfield(settingtype, :contained)

            # Check if the contained setting type were reassigned an id
            if haskey(renaming_dict, contained_type(settingtype))

                # Iterate through the settings and update the contained field
                for setting in settinglist
                    try
                        setting.contained = renaming_dict[contained_type(settingtype)][setting.contained]
                    catch
                        @warn "The container for $settingtype with id $(setting.id) was provided as $(contained_type(settingtype)) with id $(setting.contained), but not found in the data."
                        setting.contained = DEFAULT_SETTING_ID
                    end
                end
            end
        end

        # Change the id of the contained setting
        if length(settinglist) != 0 && hasfield(settingtype, :contains)

            # Check if the contains setting type were reassigned an id
            if haskey(renaming_dict, contains_type(settingtype))

                # Iterate through the settings and update the contains field
                for setting in settinglist

                    # Get the new ids of the contains settings if they can not be found in the dicitonary turn them to missing and filter them out
                    setting.contains = [get(renaming_dict[contains_type(settingtype)], sc, missing) for sc in setting.contains] |> x -> filter!(!ismissing, x)
                    if length(setting.contains) == 0
                        @warn "The container with type $settingtype with id $(setting.id) is empty."
                    end
                end
            end
        end
    end
end

"""
    _delete_dangling_for_type!(setting_list::Vector, cntnr::SettingsContainer, settingtype::Type{T}) where {T <: Setting}

Internal function barrier to clean up out-of-bounds IDs without dynamic dispatch. Asserting the concrete `settingtype` inside the loop ensures fast, type-stable access to the `:contained` and `:contains` fields of the abstract `Vector{Setting}`.
"""
function _delete_dangling_for_type!(
    setting_list::Vector,
    cntnr::SettingsContainer,
    settingtype::Type{T}
) where {T <: Setting}
    
    has_contained = hasfield(settingtype, :contained)
    has_contains = hasfield(settingtype, :contains)

    # return if the type has neither field
    if !has_contained && !has_contains
        return
    end

    for setting_abs in setting_list
        setting = setting_abs::settingtype 
        
        # Handle settings with a contained field
        if has_contained
            if setting.contained != DEFAULT_SETTING_ID
                if length(settings(cntnr)[contained_type(settingtype)]) < setting.contained
                    @warn "Setting of type $(contained_type(settingtype)) with id $(setting.id) has a contained ID that is out of bounds"
                    setting.contained = DEFAULT_SETTING_ID
                end
            end
        end

        # Handle settings with a contains field
        if has_contains
            max_bounds = length(settings(cntnr)[contains_type(settingtype)])

            # Iterate backwards
            for i in length(setting.contains):-1:1
                s = setting.contains[i]
                if max_bounds < s
                    @warn "Setting of type $(contains_type(settingtype)) with id $(setting.id) has a contains ID that is out of bounds"
                    deleteat!(setting.contains, i)
                end
            end
        end
    end
end

"""
    delete_dangling_ids!(cntnr::SettingsContainer)

Sets all dangling IDs, i.e., IDs that do not point to any setting, to the default setting ID.
"""
function delete_dangling_ids!(cntnr::SettingsContainer)
    # Iterate through the settings container
    for (type, setting_list) in settings(cntnr)
        _delete_dangling_for_type!(setting_list, cntnr, type)
    end
end


"""
    update_setting_column!(setting_vec::Vector, col_data::AbstractVector, renaming_dict, id_data::AbstractVector, ::Type{T}, ::Val{F}) where {T, F}

Internal function barrier to bulk-update setting columns without dynamic dispatch. Passing the concrete type `Type{T}` and field name `Val{F}` ensures the type assertion and `setfield!` operations remain fully type-stable when iterating over the abstract `Vector{Setting}`.
"""
function update_setting_column!(
    setting_vec::Vector,
    col_data::AbstractVector,
    renaming_dict,
    id_data::AbstractVector,
    ::Type{T},
    ::Val{F}
) where {T, F}
    has_renaming = renaming_dict !== nothing
    
    # rows name distinct settings, so they are set in parallel
    Threads.@threads for i in 1:length(id_data)
        row_id = id_data[i]
        val = col_data[i]
        
        try
            # Check if ids were reassigned and alter them accordingly
            if has_renaming
                # Check if the id is in the dictionary otherwise it might be missing
                # in the population file and the row will be ignored
                if haskey(renaming_dict, row_id)
                    obj = setting_vec[renaming_dict[row_id]]::T 
                    setfield!(obj, F, convert(fieldtype(T, F), val))
                end
            else
                # Add the value to the setting if the id was not altered
                obj = setting_vec[row_id]::T
                setfield!(obj, F, convert(fieldtype(T, F), val))
            end
        catch e
            @warn("Could not set field $F in $T with id $row_id to value $val due to error $e")
        end
    end
end

"""
    settings_from_jld2!(jld2file::String, cntnr::SettingsContainer, d::Dict= Dict())

Loads the settings saved in `jld2file` and add them to the existing SettingsContainer.
The renaming dictionary is used to
find the correct updated values of the ids of the IndividualSettings and change the values in the containers accordingly.
If the jld2file does not correspond to "" (corresponding to no settingfile) and does not exist, an error message is printed.

Both file layouts are read. From data version 3.2 on, the file's `"settings"` entry holds, per
setting type, a `table` of its scalar columns and its vector columns (`contains`) under `vectors`,
each stored flat as `values` and `offsets`: setting `i` holds `values[offsets[i]:offsets[i+1]-1]`.
Earlier files hold one DataFrame per setting type under `"data"`.
"""
function settings_from_jld2!(jld2file::String, cntnr::SettingsContainer, d::Dict = Dict())
    jld2file == "" && return
    return _add_jld2_settings!(_read_settings_jld2(jld2file), cntnr, d)
end

# The settings file's contents, one DataFrame per setting type, whichever layout the file has.
function _read_settings_jld2(jld2file::String)::Dict
    isfile(jld2file) || error("The file $jld2file does not exist.\n Please provide a valid file path pointing to the desired settingfile!")
    return jldopen(jld2file, "r") do f
        # before data version 3.2, vector columns were stored one vector per setting, which JLD2
        # reads as one dataset each
        haskey(f, "settings") || return f["data"]
        return Dict(T => _settings_table(entry) for (T, entry) in f["settings"])
    end
end

# A setting type's table with its flat vector columns restored to one vector per setting.
function _settings_table(entry)
    df = entry.table
    for (col, v) in entry.vectors
        df[!, col] = _unflatten_settings(v.offsets, v.values)
    end
    return df
end

# Splits `values` into one vector per setting; setting `i` holds `values[offsets[i]:offsets[i+1]-1]`.
_unflatten_settings(offsets::AbstractVector{<:Integer}, values::AbstractVector) =
    [values[offsets[i]:offsets[i+1]-1] for i in 1:length(offsets)-1]

# State columns the loader ignores in a settings file, so every setting starts in the same state.
const _SETTINGS_FILE_STATE_FIELDS = (:isopen, :deceased, :scale_bound, :closed_below, :contact_sampling_method)

# Adds what `_read_settings_jld2` read to `cntnr`, renaming ids through `d`.
function _add_jld2_settings!(settings::Dict, cntnr::SettingsContainer, d::Dict)
    # Default sampling method
    default_sampling = RandomSampling()

    # Get all setting types from the settings dictionary
    prov_settingtypes = DataType[eval(x) for x in keys(settings)]

    # Add all setting types to the container
    add_types!(cntnr, [s for s in prov_settingtypes if s <: Setting && isconcretetype(s)])

    # Iterate over all setting types in parallel and add the settings to the container
    for (settingtypesym, df) in settings
        settingtype::DataType = eval(settingtypesym)
        if "ags" in names(df)
            transform!(df, :ags => ByRow(AGS) => :ags)
        end

        # Handle individualsettings and containersettings differently
        if settingtype <: IndividualSetting
            setting_vec = cntnr.settings[settingtype]
            renaming_dict = haskey(d, settingtype) ? d[settingtype] : nothing
            id_data = df[!, "id"]

            # Add the correct additional values to the low level settings
            valid_cols = Symbol[]
            for col in names(df)
                symcol = Symbol(col)
                if symcol in fieldnames(settingtype) && symcol ∉ (:individuals, :id, :flat_pool, :offset, :len, :cap) && symcol ∉ _SETTINGS_FILE_STATE_FIELDS
                    push!(valid_cols, symcol)
                end
            end

            for col in valid_cols
                col_data = df[!, string(col)]
                update_setting_column!(setting_vec, col_data, renaming_dict, id_data, settingtype, Val(col))
            end

        # Handle the container settings
        else
            setting_vec = cntnr.settings[settingtype]

            # Add the container settings from the dataframe, without its state columns
            state_cols = intersect(names(df), string.(collect(_SETTINGS_FILE_STATE_FIELDS)))
            _add_container_settings!(setting_vec, Tables.columntable(select(df, Not(state_cols); copycols = false)),
                settingtype, default_sampling)

            # Sort the vector of settings by ID
            sort!(setting_vec, by = x -> x.id)

            # Check if the ids are continuous and start from 1
            if !isempty(setting_vec) && (setting_vec[1].id != 1 || setting_vec[end].id != length(setting_vec))
                d[settingtype] = Dict()
                for (i, setting) in enumerate(setting_vec)
                    d[settingtype][setting.id] = i
                    setting.id = i
                end
            end
        end
    end

    # Rename all the settings according to the new ids determined during the creation procedure
    new_setting_ids!(cntnr, d)

    # Delete all ids that are out of bounds and set them to the default setting id
    delete_dangling_ids!(cntnr)
end

# A barrier over `T`: builds one `T` per row of `cols` in parallel and appends them to `setting_vec` in row order.
function _add_container_settings!(setting_vec::Vector, cols::NamedTuple, ::Type{T}, contact_sampling_method) where {T}
    n0 = length(setting_vec)
    resize!(setting_vec, n0 + length(first(cols)))
    try
        Threads.@threads for i in eachindex(first(cols))
            setting_vec[n0 + i] = T(; contact_sampling_method = contact_sampling_method, map(c -> c[i], cols)...)
        end
    catch e
        throw(_thread_exception(e))
    end
    return setting_vec
end

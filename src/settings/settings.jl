###
### SETTINGS (TYPE DEFINITION & BASIC FUNCTIONALITY)
###
import Base.contains
export Setting, Geolocated, IndividualSetting, ContainerSetting
export GlobalSetting, Household, Municipality, DeclaredSetting, Setting
export SchoolComplex, School, SchoolYear, SchoolClass
export Department, Office, WorkplaceSite, Workplace
export ContactSamplingMethod, contact_sampling_method, contact_sampling_method!
export add!, remove!
export add_member!, remove_member!
export id, individuals
export open!, close!

###
### ABSTRACT TYPES
###
"""
Supertype for all simulation settings
"""
abstract type Setting end

#TODO decide whether we need geolocations in settings during the simulation

"""
Supertype for all simulation settings which directly contain individuals.
"""
abstract type IndividualSetting <: Setting end

"""
Supertype for all simulation settings which directly contain individuals and are geolocated.
"""
abstract type Geolocated <: IndividualSetting end

"""
Supertype for all simulation settings which act as containers of settings.
"""
abstract type ContainerSetting <: Setting end

"""
    ContactSamplingMethod

Supertype for all contact sampling methods. This type is intended to be extended by providing different sampling methods suitable for the structure of the simulation model.

Implement `sample_contacts!` for your subtype. Its `members` argument is a view of the
setting's real members, not a scratch buffer: writing to it edits membership. Read only, and
write results into `indivs`.

If its number of contacts is Poisson, also implement `contact_rate` and `contact_rate_bound`, and
optionally `sample_k_contacts!`, so a simulation can draw that number before it touches the setting and
draw each contact among the members present. If it samples without replacement, implement `with_replacement`
to return `false`, and optionally `oversampling`.
"""
abstract type ContactSamplingMethod end

###
### GLOBALSETTING
###
"""
    GlobalSetting <: IndividualSetting

A type to a setting that contains all individuals at once (mainly for testing purposes).
With this type, each individual can theoretically connect with any other individual.

There should only be one `GlobalSetting` instance in any simulation.

# Fields

- `individuals::Vector{Individual}`: List of associated individuals
- `contact_sampling_method::ContactSamplingMethod`: Sampling Method, defining how contacts are drawn.
- `isopen::Bool`: Whether the setting is open for contacts.
    conditions
- `flat_pool`, `offset`, `len`, `cap` *(internal)*: The members are `flat_pool.members[offset:(offset + len - 1)]`,
    in `cap` slots of that pool.
- `deceased`, `moved_positions` *(internal)*: How many members at the end have died, and where living
    members moved by those deaths now sit.
"""
mutable struct GlobalSetting <: IndividualSetting
    id::Int32 # ONLY ONE GLOBALSETTING SHOULD EXIST!!!
    # this setting's slots of flat_pool.members, its members in the first len
    offset::Int32
    len::Int32
    cap::Int32
    flat_pool::FlatSettingPool
    contact_sampling_method::ContactSamplingMethod
    ags::AGS # 4 bytes

    # if closed, no contacts can happen here
    isopen::Bool
    # members at the end of `individuals` who have died
    deceased::Int32
    # living members a death swapped away from their population index: id => position
    moved_positions::Dict{Int32, Int32}
end

function GlobalSetting(; id = GLOBAL_SETTING_ID, individuals = nothing, flat_pool = nothing, offset = 1, len = 0,
        cap = len, contact_sampling_method::ContactSamplingMethod, ags = AGS(), isopen = true, deceased = 0)
    flat_pool, offset, len, cap = _flat_storage(individuals, flat_pool, offset, len, cap)
    return GlobalSetting(id, offset, len, cap, flat_pool, contact_sampling_method, ags, isopen, deceased, Dict{Int32, Int32}())
end

###
### HOUSEHOLDS
###
"""
    Household <: Geolocated

A type to represent households with associated individuals as members.

# Instantiation

The instantiation requires at least an `id` that be supplied
as a keyword argument. All other fields are optional parameters.

```julia
h1 = Household(id = 1)
h2 = Household(id = 2, individuals = [i1, i2, i3])
```

# Parameters

- `id::Int32`: Unique identifier of the household
- `individuals::Vector{Individual} = []` *(optional)*: List of associated individuals
- `income::Int8 = -1` *(optional)*: Category of income for the household
- `dwelling::Int8 = -1  *(optional)*`: Category of dwelliung size
- `contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)` *(optional)*:
    Sampling Method, defining how contacts are drawn.
- `ags::AGS = AGS()` *(optional)*: The Amtlicher Gemeindeschlüssel (AGS) of the Household.
- `lon::Float32 = NaN` *(optional)*: Longitude of the household
- `lat::Float32 = NaN`: Latitude of the household
- `isopen::Bool = true` *(optional)*: Whether the setting is open for contacts.
- `flat_pool`, `offset`, `len`, `cap` *(internal)*: The members are `flat_pool.members[offset:(offset + len - 1)]`,
    in `cap` slots of the pool all households share.
- `scale_bound` *(internal)*: Upper bound on its members' scales.
- `deceased` *(internal)*: How many members at the end of `individuals` have died.
"""
mutable struct Household <: Geolocated
    # ordered so the object stays at 56 bytes, in the 64-byte size class
    id::Int32
    # this setting's slots of flat_pool.members, its members in the first len
    offset::Int32
    len::Int32
    cap::Int32
    # members at the end of `individuals` who have died
    deceased::Int32
    ags::AGS
    flat_pool::FlatSettingPool
    contact_sampling_method::ContactSamplingMethod
    lon::Float32
    lat::Float32
    # upper bound on its members' scales
    scale_bound::Float32
    income::Int8
    dwelling::Int8

    # if closed, no contacts can happen here
    isopen::Bool
end

function Household(; id, individuals = nothing, flat_pool = nothing, offset = 1, len = 0, cap = len, income = -1,
        dwelling = -1, contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0), ags = AGS(),
        lon = NaN, lat = NaN, isopen = true, scale_bound = 1, deceased = 0)
    flat_pool, offset, len, cap = _flat_storage(individuals, flat_pool, offset, len, cap)
    return Household(id, offset, len, cap, deceased, ags, flat_pool, contact_sampling_method, lon, lat, scale_bound,
        income, dwelling, isopen)
end

###
### MUNICIPALITY
###
"""
    Municipality <: IndividualSetting
    
A type to represent (geographical) municipalities.

# Instantiation

The instantiation requires at least an `id` that be supplied
as a keyword argument. All other fields are optional parameters.

```julia
m1 = Municipality(id = 1)
m2 = Municipality(id = 2, individuals = [i1, i2, i3])
```

# Parameters

- `id::Int32`: Unique identifier of the municipality
- `individuals::Vector{Individual} = []` *(optional)*: List of associated individuals
- `contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)` *(optional)*: Sampling Method, defining how contacts are drawn.
- `ags::AGS = AGS()` *(optional)*: The Amtlicher Gemeindeschlüssel (AGS) of the municipality.
- `isopen::Bool = true` *(optional)*: Whether the setting is open for contacts.
- `flat_pool`, `offset`, `len`, `cap` *(internal)*: The members are `flat_pool.members[offset:(offset + len - 1)]`,
    in `cap` slots of the pool all municipalities share.
- `scale_bound` *(internal)*: Upper bound on its members' scales.
- `deceased` *(internal)*: How many members at the end of `individuals` have died.
"""
mutable struct Municipality <: IndividualSetting
    id::Int32 # 4 bytes // Municipality identifier
    # this setting's slots of flat_pool.members, its members in the first len
    offset::Int32
    len::Int32
    cap::Int32
    flat_pool::FlatSettingPool
    contact_sampling_method::ContactSamplingMethod
    ags::AGS # 4 bytes
    # if closed, no contacts can happen here
    isopen::Bool

    # upper bound on its members' scales
    scale_bound::Float32
    # members at the end of `individuals` who have died
    deceased::Int32
end

function Municipality(; id, individuals = nothing, flat_pool = nothing, offset = 1, len = 0, cap = len,
        contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0), ags = AGS(), isopen = true,
        scale_bound = 1, deceased = 0)
    flat_pool, offset, len, cap = _flat_storage(individuals, flat_pool, offset, len, cap)
    return Municipality(id, offset, len, cap, flat_pool, contact_sampling_method, ags, isopen, scale_bound, deceased)
end

###
### DECLAREDSETTING
###
"""
    DeclaredSetting{S} <: IndividualSetting

A setting type declared by name `S` rather than written as a struct, e.g. by a `[Settings.Gym]`
config section or `declare_setting_type!("Gym")`.
"""
mutable struct DeclaredSetting{S} <: IndividualSetting
    id::Int32
    # this setting's slots of flat_pool.members, its members in the first len
    offset::Int32
    len::Int32
    cap::Int32
    flat_pool::FlatSettingPool
    contact_sampling_method::ContactSamplingMethod
    ags::AGS
    # if closed, no contacts can happen here
    isopen::Bool

    # upper bound on its members' scales
    scale_bound::Float32
    # members at the end of `individuals` who have died
    deceased::Int32
end

function DeclaredSetting{S}(; id, individuals = nothing, flat_pool = nothing, offset = 1, len = 0, cap = len,
        contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0), ags = AGS(), isopen = true,
        scale_bound = 1, deceased = 0) where {S}
    flat_pool, offset, len, cap = _flat_storage(individuals, flat_pool, offset, len, cap)
    return DeclaredSetting{S}(id, offset, len, cap, flat_pool, contact_sampling_method, ags, isopen, scale_bound, deceased)
end

setting_type_name(::Type{DeclaredSetting{S}}) where {S} = string(S)

# The settings no container holds. Each keeps its members in slots of its type's FlatSettingPool.
const FlatSetting = Union{GlobalSetting, Household, Municipality, DeclaredSetting}

# What a flat setting's keyword constructor stores: its own `individuals` in a pool of their own,
# or slots of a shared pool.
function _flat_storage(individuals, flat_pool, offset, len, cap)
    if flat_pool === nothing
        pool = FlatSettingPool(individuals === nothing ? Individual[] : individuals)
        return pool, 1, length(pool.members), length(pool.members)
    end
    individuals === nothing || throw(ArgumentError("pass either `individuals` or `flat_pool`, not both"))
    return flat_pool, offset, len, cap
end

# The default would print the whole pool
Base.show(io::IO, s::IndividualSetting) = print(io, setting_type_name(typeof(s)), "(id = ", id(s), ", ", length(individuals(s)), " individuals)")
Base.show(io::IO, s::ContainerSetting) = print(io, setting_type_name(typeof(s)), "(id = ", id(s), ")")

###
### SCHOOLCLASS
###

"""
    SchoolClass <: Geolocated

A type to represent school classes. Should always be part of a school.

# Instantiation

The instantiation requires at least an `id` that be supplied
as a keyword argument. All other fields are optional parameters.

```julia
c1 = SchoolClass(id = 1)
c2 = SchoolClass(id = 2, individuals = [i1, i2, i3])
```

# Parameters

- `id::Int32`: Unique identifier of the school class
- `type::Int32 = -1` *(optional)*: Type of school class (e.g. grade)
- `contained::Int32 = DEFAULT_SETTING_ID` *(optional)*: Parent setting id (`SchoolYear`)
- `contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)` *(optional)*:
    Sampling Method, defining how contacts are drawn.
- `ags::Int32 = AGS()` *(optional)*: The Amtlicher Gemeindeschlüssel (AGS) of the schoolclass.
- `lon::Float32 = NaN` *(optional)*: Longitude of the schoolclass
- `lat::Float32 = NaN` *(optional)*: Latitude of the schoolclass
- `isopen::Bool = true` *(optional)*: Whether the setting is open for contacts.
- `pool` *(internal)*: The hierarchy's shared member storage. Members are held there rather
    than in this setting, so its containers can address them without a copy.
- `pool_offset`, `pool_length` *(internal)*: Where this setting's members sit in that pool.
    `individuals(s)` is a view of exactly that span.
- `pool_leaf` *(internal)*: This setting's index in `pool.leaves`, which is how a member edit
    finds the block it has to dirty.
- `individuals::Vector{Individual} = []` *(optional)*: The members, held here until the pool is built
    and while an edit waits for a repack, `nothing` otherwise. Read them with `individuals(s)`.
- `scale_bound` *(internal)*: Upper bound on its members' scales.
- `deceased` *(internal)*: How many members at the end of `individuals` have died.
"""
@with_kw_noshow mutable struct SchoolClass <: Geolocated
    id::Int32 # 4 bytes
    type::Int32 = -1 # 1 byte
    contained::Int32 = DEFAULT_SETTING_ID # 4 bytes
    contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)
    ags::AGS= AGS() # 4 bytes
    lon::Float32 = NaN # 4 bytes
    lat::Float32 = NaN # 4 bytes

    # if closed, no contacts can happen here
    isopen::Bool = true

    # position of this setting's members in its hierarchy's HierarchicalSettingPool (0 = not pooled)
    pool_offset::Int32 = 0
    pool_length::Int32 = 0
    # index in pool.leaves, so an edit finds the block it dirties without a search
    pool_leaf::Int32 = 0
    # the members until the pool is built, or while an edit waits for a repack; nothing otherwise
    individuals::Union{Nothing, Vector{Individual}} = Vector{Individual}()
    pool::Union{Nothing, HierarchicalSettingPool} = nothing
    # upper bound on its members' scales
    scale_bound::Float32 = 1
    # members at the end of `individuals` who have died
    deceased::Int32 = 0

end

###
### SCHOOL YEAR
###

"""
    SchoolYear <: ContainerSetting

A type to represent a schoolyear (which has classes).

# Instantiation

The instantiation requires at least an `id` that be supplied
as a keyword argument. All other fields are optional parameters.

```julia
y1 = SchoolYear(id = 1)
y2 = SchoolYear(id = 2, contains = [13, 14, 15]) # contains IDs of school classes
```

# Parameters

- `id::Int32`: Unique identifier of the schoolyear
- `contains::Vector{Int32} = []` *(optional)*: List of associated `SchoolClass`es
- `contained::Int32 = DEFAULT_SETTING_ID` *(optional)*:  Parent setting id (`School`)
- `type::Int32 = -1` *(optional)*: Type of school year (e.g. grade)
- `contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)` *(optional)*: Sampling Method, defining how contacts are drawn.
- `isopen::Bool = true` *(optional)*: Whether the setting is open for contacts.
- `pool` *(internal)*: The hierarchy's shared member storage, holding the members of every
    leaf below this container.
- `pool_offset`, `pool_length` *(internal)*: The span of that pool covering this container's
    members. A container stores no members itself, so `living_members` hands back this span
    instead of collecting them; refreshed by every repack.
- `pool_runs` *(internal)*: The frame when a member sits in two leaves below or a member below has
    died, `nothing` when the span covers each living member once.
- `closed_below` *(internal)*: How many settings below are closed.
- `scale_bound` *(internal)*: Upper bound on the scales of the members below.
"""
@with_kw_noshow mutable struct SchoolYear <: ContainerSetting
    id::Int32 # 4 bytes
    contains::Vector{Int32} = [] # 40 + n*4 bytes
    contained::Int32 = DEFAULT_SETTING_ID
    type::Int32 = -1# 1 byte
    contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)
    ags::AGS = AGS()

    # if closed, no contacts can happen here
    isopen::Bool = true
    # how many settings below this one are closed
    closed_below::Int32 = 0

    # position of this setting's members in its hierarchy's HierarchicalSettingPool (0 = not pooled)
    pool_offset::Int32 = 0
    pool_length::Int32 = 0
    # set when a member sits in two leaves below or someone below has died
    pool_runs::Union{Nothing, MemberRuns} = nothing
    pool::Union{Nothing, HierarchicalSettingPool} = nothing
    # upper bound on the scales of the members below, refreshed with the span
    scale_bound::Float32 = 1

end

###
### SCHOOL
###
"""
    School <: ContainerSetting

A type to represent a school (which has years and classes).

# Instantiation

The instantiation requires at least an `id` that be supplied
as a keyword argument. All other fields are optional parameters.

```julia
s1 = School(id = 1)
s2 = School(id = 2, contains = [13, 14, 15]) # contains IDs of school years
```

# Parameters

- `id::Int32`: Unique identifier of the school
- `contains::Vector{Int32} = []` *(optional)*: List of associated `SchoolYears`s
- `contained::Int32 = DEFAULT_SETTING_ID` *(optional)*:  Parent setting id (`SchoolComplex`)
- `type::Int32 = -1` *(optional)*: Type of school (e.g. primary, highschool, ...)
- `contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)` *(optional)*: Sampling Method, defining how contacts are drawn.
- `isopen::Bool = true` *(optional)*: Whether the setting is open for contacts.
- `pool` *(internal)*: The hierarchy's shared member storage, holding the members of every
    leaf below this container.
- `pool_offset`, `pool_length` *(internal)*: The span of that pool covering this container's
    members. A container stores no members itself, so `living_members` hands back this span
    instead of collecting them; refreshed by every repack.
- `pool_runs` *(internal)*: The frame when a member sits in two leaves below or a member below has
    died, `nothing` when the span covers each living member once.
- `closed_below` *(internal)*: How many settings below are closed.
- `scale_bound` *(internal)*: Upper bound on the scales of the members below.
"""
@with_kw_noshow mutable struct School <: ContainerSetting
    id::Int32 # 4 bytes
    contains::Vector{Int32} = [] # 40 + n*4 bytes
    contained::Int32 = DEFAULT_SETTING_ID
    type::Int32 = -1# 1 byte
    contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)
    ags::AGS = AGS()
    # if closed, no contacts can happen here
    isopen::Bool = true
    # how many settings below this one are closed
    closed_below::Int32 = 0

    # position of this setting's members in its hierarchy's HierarchicalSettingPool (0 = not pooled)
    pool_offset::Int32 = 0
    pool_length::Int32 = 0
    # set when a member sits in two leaves below or someone below has died
    pool_runs::Union{Nothing, MemberRuns} = nothing
    pool::Union{Nothing, HierarchicalSettingPool} = nothing
    # upper bound on the scales of the members below, refreshed with the span
    scale_bound::Float32 = 1

end

###
### SCHOOL COMPLEX
###
"""
    SchoolComplex <: ContainerSetting

A type to represent a school complex (which has schools).

# Instantiation

The instantiation requires at least an `id` that be supplied
as a keyword argument. All other fields are optional parameters.

```julia
sc1 = SchoolComplex(id = 1)
sc2 = SchoolComplex(id = 2, contains = [13, 14, 15]) # contains IDs of schools
```

# Parameters

- `id::Int32`: Unique identifier of the school complex
- `contains::Vector{Int32} = []` *(optional)*: List of associated `School`s
- `contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)` *(optional)*: Sampling Method, defining how contacts are drawn.
- `isopen::Bool = true` *(optional)*: Whether the setting is open for contacts.
- `pool` *(internal)*: The hierarchy's shared member storage, holding the members of every
    leaf below this container.
- `pool_offset`, `pool_length` *(internal)*: The span of that pool covering this container's
    members. A container stores no members itself, so `living_members` hands back this span
    instead of collecting them; refreshed by every repack.
- `pool_runs` *(internal)*: The frame when a member sits in two leaves below or a member below has
    died, `nothing` when the span covers each living member once.
- `closed_below` *(internal)*: How many settings below are closed.
- `scale_bound` *(internal)*: Upper bound on the scales of the members below.
"""
@with_kw_noshow mutable struct SchoolComplex <: ContainerSetting
    id::Int32 # 4 bytes
    contains::Vector{Int32} = [] # 40 + n*4 bytes
     type::Int32 = -1# 1 byte
    contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)
    ags::AGS = AGS()

    # if closed, no contacts can happen here
    isopen::Bool = true
    # how many settings below this one are closed
    closed_below::Int32 = 0

    # position of this setting's members in its hierarchy's HierarchicalSettingPool (0 = not pooled)
    pool_offset::Int32 = 0
    pool_length::Int32 = 0
    # set when a member sits in two leaves below or someone below has died
    pool_runs::Union{Nothing, MemberRuns} = nothing
    pool::Union{Nothing, HierarchicalSettingPool} = nothing
    # upper bound on the scales of the members below, refreshed with the span
    scale_bound::Float32 = 1

end

###
### WORKPLACE
###

"""
    WorkplaceSite <: ContainerSetting

Represents a Workplace site in the simulation.

# Instantiation

The instantiation requires at least an `id` that be supplied
as a keyword argument. All other fields are optional parameters.

```julia
ws1 = WorkplaceSite(id = 1)
ws2 = WorkplaceSite(id = 2, contains = [13, 14, 15]) # contains IDs of Workplaces
```

# Parameters

- `id::Int32`: Unique identifier of the workplace.
- `contains::Vector{Int32} = []` *(optional)*: List of associated `Workplace`s
- `type::Int32 = -1` *(optional)*: Numerical code representing the type of workplace site.
- `contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)` *(optional)*: Sampling Method, defining how contacts are drawn.
- `isopen::Bool = true` *(optional)*: Whether the setting is open for contacts.
- `pool` *(internal)*: The hierarchy's shared member storage, holding the members of every
    leaf below this container.
- `pool_offset`, `pool_length` *(internal)*: The span of that pool covering this container's
    members. A container stores no members itself, so `living_members` hands back this span
    instead of collecting them; refreshed by every repack.
- `pool_runs` *(internal)*: The frame when a member sits in two leaves below or a member below has
    died, `nothing` when the span covers each living member once.
- `closed_below` *(internal)*: How many settings below are closed.
- `scale_bound` *(internal)*: Upper bound on the scales of the members below.
"""
@with_kw_noshow mutable struct WorkplaceSite <: ContainerSetting
    id::Int32 # 4 bytes
    contains::Vector{Int32} = [] # 40 + n*4 bytes
    type::Int32 = -1# 1 byte
    contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)
    ags::AGS = AGS()

    # if closed, no contacts can happen here
    isopen::Bool = true
    # how many settings below this one are closed
    closed_below::Int32 = 0

    # position of this setting's members in its hierarchy's HierarchicalSettingPool (0 = not pooled)
    pool_offset::Int32 = 0
    pool_length::Int32 = 0
    # set when a member sits in two leaves below or someone below has died
    pool_runs::Union{Nothing, MemberRuns} = nothing
    pool::Union{Nothing, HierarchicalSettingPool} = nothing
    # upper bound on the scales of the members below, refreshed with the span
    scale_bound::Float32 = 1

end

"""
    Workplace <: ContainerSetting

Represents a workplace in the simulation.

# Instantiation

The instantiation requires at least an `id` that be supplied
as a keyword argument. All other fields are optional parameters.

```julia
ws1 = Workplace(id = 1)
ws2 = Workplace(id = 2, contains = [13, 14, 15]) # contains IDs of Departments
```

# Parameters

- `id::Int32`: Unique identifier of the workplace.
- `contains::Vector{Int32} = []` *(optional)*: List of associated `Department`s
- `contained::Int32 = DEFAULT_SETTING_ID` *(optional)*: Parent setting id (`WorkplaceSite`)
- `type::Int32 = -1` *(optional)*: Numerical code representing the type of workplace (e.g., farm, office).
- `contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)` *(optional)*:
    Sampling Method, defining how contacts are drawn.
- `isopen::Bool = true` *(optional)*: Whether the setting is open for contacts.
- `pool` *(internal)*: The hierarchy's shared member storage, holding the members of every
    leaf below this container.
- `pool_offset`, `pool_length` *(internal)*: The span of that pool covering this container's
    members. A container stores no members itself, so `living_members` hands back this span
    instead of collecting them; refreshed by every repack.
- `pool_runs` *(internal)*: The frame when a member sits in two leaves below or a member below has
    died, `nothing` when the span covers each living member once.
- `closed_below` *(internal)*: How many settings below are closed.
- `scale_bound` *(internal)*: Upper bound on the scales of the members below.
"""
@with_kw_noshow mutable struct Workplace <: ContainerSetting
    id::Int32 # 4 bytes
    contains::Vector{Int32} = [] # 40 + n*4 bytes
    contained::Int32 = DEFAULT_SETTING_ID
    type::Int32 = -1 # 1 byte
    contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)
    ags::AGS = AGS()
    # if closed, no contacts can happen here
    isopen::Bool = true
    # how many settings below this one are closed
    closed_below::Int32 = 0

    # position of this setting's members in its hierarchy's HierarchicalSettingPool (0 = not pooled)
    pool_offset::Int32 = 0
    pool_length::Int32 = 0
    # set when a member sits in two leaves below or someone below has died
    pool_runs::Union{Nothing, MemberRuns} = nothing
    pool::Union{Nothing, HierarchicalSettingPool} = nothing
    # upper bound on the scales of the members below, refreshed with the span
    scale_bound::Float32 = 1

end

"""
    Department <: ContainerSetting

Represents a department within a workplace in the simulation.

# Instantiation

The instantiation requires at least an `id` that be supplied
as a keyword argument. All other fields are optional parameters.

```julia
d1 = Department(id = 1)
d2 = Department(id = 2, contains = [13, 14, 15]) # contains IDs of Offices
```

# Parameters

- `id::Int32`: Unique identifier of the department.
- `contains::Vector{Int32} = []` *(optional)*: List of associated `Office`s
- `contained::Int32 = DEFAULT_SETTING_ID` *(optional)*: Parent setting id (`Workplace`)
- `type::Int32 = -1` *(optional)*: Numerical code representing the type of department.
- `contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)` *(optional)*:
    Sampling Method, defining how contacts are drawn.
- `isopen::Bool = true` *(optional)*: Whether the setting is open for contacts.
- `pool` *(internal)*: The hierarchy's shared member storage, holding the members of every
    leaf below this container.
- `pool_offset`, `pool_length` *(internal)*: The span of that pool covering this container's
    members. A container stores no members itself, so `living_members` hands back this span
    instead of collecting them; refreshed by every repack.
- `pool_runs` *(internal)*: The frame when a member sits in two leaves below or a member below has
    died, `nothing` when the span covers each living member once.
- `closed_below` *(internal)*: How many settings below are closed.
- `scale_bound` *(internal)*: Upper bound on the scales of the members below.
"""
@with_kw_noshow mutable struct Department <: ContainerSetting
    id::Int32 # 4 bytes
    contains::Vector{Int32} = [] # 40 + n*4 bytes
    contained::Int32 = DEFAULT_SETTING_ID
    type::Int32 = -1# 1 byte
    contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)
    ags::AGS = AGS()

    
    
    # if closed, no contacts can happen here
    isopen::Bool = true
    # how many settings below this one are closed
    closed_below::Int32 = 0

    # position of this setting's members in its hierarchy's HierarchicalSettingPool (0 = not pooled)
    pool_offset::Int32 = 0
    pool_length::Int32 = 0
    # set when a member sits in two leaves below or someone below has died
    pool_runs::Union{Nothing, MemberRuns} = nothing
    pool::Union{Nothing, HierarchicalSettingPool} = nothing
    # upper bound on the scales of the members below, refreshed with the span
    scale_bound::Float32 = 1

end


"""
    Office <: Geolocated    

Represents an office within a department in the simulation.

# Instantiation

The instantiation requires at least an `id` that be supplied
as a keyword argument. All other fields are optional parameters.

```julia
o1 = Office(id = 1)
o2 = Office(id = 2, individuals = [i1, i2, i3])
```

# Parameters

- `id::Int32`: Unique identifier of the office.
- `contained::Int32 = DEFAULT_SETTING_ID` *(optional)*: Parent setting id (`Department`) 
- `contained_type::DataType = Department` *(optional)*: Parent setting tye (`Department`)
- `type::Int32 = -1` *(optional)*: Numerical code representing the type of office
- `contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)` *(optional)*:
    Sampling Method, defining how contacts are drawn
- `ags::AGS = AGS()` *(optional)*: The Amtlicher Gemeindeschlüssel (AGS) of the office
- `inroom::Int8 = -1` *(optional)*: Describes the amount of indoor work done in the office
- `workhome::Int8 = -1` *(optional)*: Describes the amount of work done from home
- `lon::Float32 = NaN` *(optional)*: Longitude of the office
- `lat::Float32 = NaN` *(optional)*: Latitude of the office
- `isopen::Bool = true` *(optional)*: Whether the setting is open for contacts
- `pool` *(internal)*: The hierarchy's shared member storage. Members are held there rather
    than in this setting, so its containers can address them without a copy.
- `pool_offset`, `pool_length` *(internal)*: Where this setting's members sit in that pool.
    `individuals(s)` is a view of exactly that span.
- `pool_leaf` *(internal)*: This setting's index in `pool.leaves`, which is how a member edit
    finds the block it has to dirty.
- `individuals::Vector{Individual} = []` *(optional)*: The members, held here until the pool is built
    and while an edit waits for a repack, `nothing` otherwise. Read them with `individuals(s)`.
- `scale_bound` *(internal)*: Upper bound on its members' scales.
- `deceased` *(internal)*: How many members at the end of `individuals` have died.
"""
@with_kw_noshow mutable struct Office <: Geolocated
    id::Int32 # 4 bytes
    contained::Int32 = DEFAULT_SETTING_ID
    type::Int32 = -1# 1 byte
    contact_sampling_method::ContactSamplingMethod = ContactparameterSampling(0)
    ags::AGS= AGS() # 4 bytes
    inroom::Int8 = -1 # 1 byte
    workhome::Int8 = -1 # 1 byte
    lon::Float32 = NaN # 4 bytes
    lat::Float32 = NaN # 4 bytes


    # if closed, no contacts can happen here
    isopen::Bool = true

    # position of this setting's members in its hierarchy's HierarchicalSettingPool (0 = not pooled)
    pool_offset::Int32 = 0
    pool_length::Int32 = 0
    # index in pool.leaves, so an edit finds the block it dirties without a search
    pool_leaf::Int32 = 0
    # the members until the pool is built, or while an edit waits for a repack; nothing otherwise
    individuals::Union{Nothing, Vector{Individual}} = Vector{Individual}()
    pool::Union{Nothing, HierarchicalSettingPool} = nothing
    # upper bound on its members' scales
    scale_bound::Float32 = 1
    # members at the end of `individuals` who have died
    deceased::Int32 = 0

end

###
### GENERAL SETTING INTERFACE
###
#   You can override the functions for different settings, but this is the default behaviour   
#   A Setting should thus have the following fields by default
#       id, individuals, contact_sampling_method, isopen

"""
    id(setting::Setting)

Returns the unique identifier of the setting.
"""
function id(setting::Setting)::Int32
    return setting.id
end

"""
    contact_sampling_method(setting::Setting)

Returns `ContactSamplingMethod` of this setting.
"""
function contact_sampling_method(setting::Setting)
    return setting.contact_sampling_method
end

"""
    contact_sampling_method!(setting::Setting, csm::ContactSamplingMethod)

Sets the `ContactSamplingMethod` of this setting to the provided method. During a simulation use
`contact_sampling_method!(sim, setting, csm)`, which keeps the simulation's contact rate bound current.
"""
function contact_sampling_method!(setting::Setting, csm::ContactSamplingMethod)
    _ahead_rate_bound(csm) > _ahead_rate_bound(setting.contact_sampling_method) &&
        @warn "The new contact sampling method of a $(typeof(setting)) may draw more contacts than the old one. " *
            "In a simulation, set it with `contact_sampling_method!(sim, setting, csm)`, or contacts may be missed." maxlog = 1
    return _assign_contact_sampling_method!(setting, csm)
end

# Stores a copy of `csm` in `setting`, cleared of the copied method's member caches.
function _assign_contact_sampling_method!(setting::Setting, csm::ContactSamplingMethod)
    # deepcopy: settings must not share a mutable sampling-method cache
    setting.contact_sampling_method = deepcopy(csm)
    membership_changed!(setting.contact_sampling_method, setting)
    return setting.contact_sampling_method
end

# helpers: storage in setting_pool_methods.jl, plan entries in activity_plans.jl, scale bounds and
# Simulation wrappers in setting_methods.jl
"""
    add_member!(setting::IndividualSetting, individual::Individual, pop::Population; primary::Bool = false, scale::Real = 1.0)

Adds the given individual to the setting and the matching entry at `scale` to their activity
plan, as their primary setting of that type if `primary`. Throws if they already belong to it.
Must not be called while the threaded transmission phase is running.
"""
function add_member!(setting::IndividualSetting, individual::Individual, pop::Population; primary::Bool = false, scale::Real = 1.0)
    plans = activity_plans(pop)
    # checked before the member list is touched, so a refusal leaves both sides as they were
    plan_slot(plans, individual, typeof(setting), id(setting)) == 0 || throw(ArgumentError(
        "individual $(id(individual)) is already a member of $(typeof(setting)) $(id(setting))"))
    _check_scale_field(typeof(setting), Float16(scale))
    _check_plan_room(individual)
    _store_member!(setting, individual, plans)
    entry = PlanEntry(typeof(setting), id(setting), length(individuals(setting)), scale)
    plan_add!(plans, individual, entry; primary = primary)
    # a newcomer joins the living members, ahead of the deceased
    _deceased(setting) > 0 && _swap_members!(setting, length(individuals(setting)), _alive(setting), plans)
    stored = Float32(entry_scale(entry))
    stored > _scale_bound(setting) && _set_scale_bound!(setting, stored)
    membership_changed!(contact_sampling_method(setting), setting, individual, 1)
    return nothing
end

"""
    remove_member!(setting::IndividualSetting, individual::Individual, pop::Population)

Removes the given individual from the setting and their matching plan entry, or does nothing
if they are not a member. Must not be called while the threaded transmission phase is running.
"""
function remove_member!(setting::IndividualSetting, individual::Individual, pop::Population)
    plans = activity_plans(pop)
    members = individuals(setting)
    idx = findfirst(i -> i === individual, members)
    isnothing(idx) && return nothing
    was_alive = !_is_deceased(setting, idx)
    if !was_alive
        _add_deceased!(setting, -1)
    elseif _deceased(setting) > 0
        # swap-with-last would pull a deceased member forward, so move to the last living slot first
        _swap_members!(setting, idx, _alive(setting), plans)
        idx = _alive(setting)
    end
    # the member that swap-with-last will move into `idx`
    displaced = @inbounds members[end]
    _unstore_member!(setting, individual, idx, plans)

    T = typeof(setting)
    sid = id(setting)
    slot = plan_slot(plans, individual, T, sid)
    slot != 0 && plan_remove!(plans, individual, slot)
    if displaced !== individual
        dslot = plan_slot(plans, displaced, T, sid)
        dslot != 0 && plan_set_member_index!(plans, dslot, idx)
    end
    # the removed member may have held the bound
    _scale_bound(setting) > 1 && _refresh_scale_bound!(plans, setting)
    # a deceased member had already left the living members, but the member list still changed
    if was_alive
        membership_changed!(contact_sampling_method(setting), setting, individual, -1)
    else
        membership_changed!(contact_sampling_method(setting), setting)
    end
    return nothing
end

"""
    mark_deceased!(setting::IndividualSetting, individual::Individual, pop::Population)

Takes a member out of the setting's contacts but keeps the membership. Does nothing if they
are not a member or have already been marked.
"""
function mark_deceased!(setting::T, individual::Individual, pop::Population) where {T<:IndividualSetting}
    plans = activity_plans(pop)
    _check_indexed(plans)
    slot = plan_slot(plans, individual, T, id(setting))
    slot == 0 && return nothing
    idx = Int(member_index(@inbounds plans.entries[slot]))
    _is_deceased(setting, idx) && return nothing
    _swap_members!(setting, idx, _alive(setting), plans)
    _add_deceased!(setting, 1)
    # the deceased member may have held the bound
    _scale_bound(setting) > 1 && _refresh_scale_bound!(plans, setting)
    membership_changed!(contact_sampling_method(setting), setting, individual, -1)
    return nothing
end

# Swaps two members and repoints their plan entries.
function _swap_members!(s::T, i::Int, j::Int, plans) where {T<:IndividualSetting}
    i == j && return nothing
    v = individuals(s)
    @inbounds a, b = v[i], v[j]
    @inbounds v[i], v[j] = b, a
    sa = plan_slot(plans, a, T, id(s))
    sa == 0 || plan_set_member_index!(plans, sa, j)
    sb = plan_slot(plans, b, T, id(s))
    sb == 0 || plan_set_member_index!(plans, sb, i)
    return nothing
end

# Puts the members back in population order, as the constructor built them, and repoints the entries
# of those that moved. Returns whether any moved. `keys`, `perm` and `buf` are scratch.
function _sort_members!(s::T, plans, pop::Population, keys::Vector{Int32}, perm::Vector{Int},
                        buf::Vector{Individual}) where {T<:IndividualSetting}
    v = individuals(s)
    m = length(v)
    resize!(keys, m)
    @inbounds for k in 1:m
        keys[k] = Int32(_individual_index(pop, id(v[k])))
    end
    issorted(keys) && return false
    resize!(perm, m)
    # QuickSort needs no scratch buffer; the keys are unique, so stability doesn't matter
    sortperm!(perm, keys; alg = QuickSort)
    resize!(buf, m)
    copyto!(buf, v)
    sid = id(s)
    @inbounds for k in 1:m
        j = perm[k]
        j == k && continue
        member = buf[j]
        v[k] = member
        slot = plan_slot(plans, member, T, sid)
        slot == 0 || plan_set_member_index!(plans, slot, k)
    end
    return true
end

# returns the deceased to the setting's frame, for a simulation that is reset
function _clear_deceased!(s::IndividualSetting, plans)
    _deceased(s) == 0 && return nothing
    _add_deceased!(s, -_deceased(s))
    _refresh_scale_bound!(plans, s)
    membership_changed!(contact_sampling_method(s), s)
    return nothing
end

# changes the deceased count, dirtying the pool so its frames follow
function _add_deceased!(s::IndividualSetting, n::Int)
    s.deceased += Int32(n)
    pool = _pool(s)
    if pool !== nothing
        pool.deceased += n
        _mark_dirty!(pool, s)
    end
    return nothing
end

# The GlobalSetting always holds the whole population, so its membership is not editable and nobody
# holds a plan entry for it.
add_member!(::GlobalSetting, ::Individual, ::Population; primary::Bool = false, scale::Real = 1.0) =
    throw(ArgumentError("GlobalSetting always holds the entire population; membership cannot be edited"))
remove_member!(::GlobalSetting, ::Individual, ::Population) =
    throw(ArgumentError("GlobalSetting always holds the entire population; membership cannot be edited"))

# `individual`'s position in the GlobalSetting: its population index, unless a death moved it.
@inline function _global_position(gs::GlobalSetting, individual::Individual, pop::Population)::Int
    k = _individual_index(pop, id(individual))
    return isempty(gs.moved_positions) ? k : Int(get(gs.moved_positions, id(individual), k))
end

# Swaps the dead member with the last living one, as in other settings, and records where the moved member
# now sits. Nobody holds a plan entry here, so the position comes from `_global_position`.
function mark_deceased!(gs::GlobalSetting, individual::Individual, pop::Population)
    v = individuals(gs)
    i = _global_position(gs, individual, pop)
    # a member not in its slot has already died
    (1 <= i <= _alive(gs) && v[i] === individual) || return nothing
    j = _alive(gs)
    if i != j
        moved = v[j]
        v[i], v[j] = moved, individual
        gs.moved_positions[id(moved)] = Int32(i)
    end
    delete!(gs.moved_positions, id(individual))
    _add_deceased!(gs, 1)
    membership_changed!(contact_sampling_method(gs), gs, individual, -1)
    return nothing
end

# Puts every member back at its population index, for a simulation that is reset. Runs before the
# deceased count is cleared.
function _restore_population_order!(gs::GlobalSetting, pop::Population)
    (_deceased(gs) == 0 && isempty(gs.moved_positions)) && return nothing
    v = individuals(gs)
    for m in copy(v)
        v[_individual_index(pop, id(m))] = m
    end
    empty!(gs.moved_positions)
    return nothing
end


"""
    contains(setting::ContainerSetting)

Returns the `contains` value of the given `ContainerSetting`.

"""
function contains(setting::ContainerSetting)
    return setting.contains
end

"""
    contains_type(::Type{T}) where {T<:ContainerSetting}

Returns the concrete setting type contained by a `ContainerSetting` of type `T`.
Encoded in the type domain (not stored as a field) so it is recovered by dispatch as a
compile-time constant, enabling type-stable recursion into the contained settings.
"""
contains_type(::Type{SchoolYear}) = SchoolClass
contains_type(::Type{School}) = SchoolYear
contains_type(::Type{SchoolComplex}) = School
contains_type(::Type{Department}) = Office
contains_type(::Type{Workplace}) = Department
contains_type(::Type{WorkplaceSite}) = Workplace

"""
    contains_type(setting::ContainerSetting)

Returns the `contains_type` of the given `ContainerSetting` instance. Forwards to the
type-based trait on `typeof(setting)`.
"""
contains_type(setting::ContainerSetting) = contains_type(typeof(setting))

"""
    contained(setting::Setting)

Returns the `contained` value of the given `Setting`.

"""
function contained(setting::Setting)
    return setting.contained
end

"""
    contained_type(::Type{T}) where {T<:Setting}

Returns the concrete setting type that contains a setting of type `T` (its parent in the
hierarchy). Encoded in the type domain (not stored as a field). Defined only for non-root
types; the root containers (`SchoolComplex`, `WorkplaceSite`) have no parent and no method.
"""
contained_type(::Type{SchoolClass}) = SchoolYear
contained_type(::Type{SchoolYear}) = School
contained_type(::Type{School}) = SchoolComplex
contained_type(::Type{Office}) = Department
contained_type(::Type{Department}) = Workplace
contained_type(::Type{Workplace}) = WorkplaceSite

"""
    contained_type(setting::Setting)

Returns the `contained_type` of the given `Setting` instance. Forwards to the type-based
trait on `typeof(setting)`.
"""
contained_type(setting::Setting) = contained_type(typeof(setting))

# The individual-setting type at the bottom of `T`'s hierarchy, `T` itself for an individual setting.
_leaf_type(::Type{T}) where {T<:IndividualSetting} = T
_leaf_type(::Type{T}) where {T<:ContainerSetting} = _leaf_type(contains_type(T))

# The type of the level above `T`, or `Nothing` at the top. `hasfield` folds, so this is static.
@inline _parent_type(::Type{T}) where {T<:Setting} = hasfield(T, :contained) ? contained_type(T) : Nothing

"""
    individuals(setting::IndividualSetting)

Returns the individuals associated with the given setting, as a view of wherever they are stored. Don't edit it; use `add_member!`/`remove_member!`.
"""
function individuals(setting::IndividualSetting)
    members, offset, len = _member_storage(setting)
    return view(members, Int(offset):(Int(offset) + Int(len) - 1))
end

individuals(s::FlatSetting) = view(s.flat_pool.members, _flat_range(s))

# the setting's positions in its flat pool
_flat_range(s::FlatSetting) = Int(s.offset):(Int(s.offset) + Int(s.len) - 1)


Base.size(setting::IndividualSetting) = setting |> individuals |> length


### CREATION OF SETTINGS

"""
    construct_and_add_settings!(container_vec::Vector, members::Vector{Individual}, starts::Vector{Int32}, ids::AbstractVector{Int32}, settingtype::Type{T}, member_scales, flat, default_sampling) where {T <: Setting}

Helper function to construct the settings `_place_members!` laid out, in ascending id order and
without dynamic dispatch: the setting with id `ids[k]` holds `members[starts[k]:(starts[k + 1] - 1)]`,
in the flat pool `flat` or in a vector of its own, and ids without members get no setting. Sets
each setting's scale bound from `member_scales`, the members' scales by position, or to 1 without them.
"""
function construct_and_add_settings!(
    container_vec::Vector,
    members::Vector{Individual},
    starts::Vector{Int32},
    ids::AbstractVector{Int32},
    settingtype::Type{T},
    member_scales::Union{Nothing, Vector{Float16}},
    flat::Union{Nothing, FlatSettingPool},
    default_sampling
) where {T <: Setting}
    n = length(ids)
    n == 0 && return nothing

    # chunks of the ids; settings per chunk, counted in parallel, give each chunk the position of
    # its first setting
    chunks = _thread_chunks(1:n)
    nsettings = zeros(Int, length(chunks) + 1)
    Threads.@threads for c in eachindex(chunks)
        m = 0
        @inbounds for k in chunks[c]
            starts[k + 1] > starts[k] && (m += 1)
        end
        @inbounds nsettings[c + 1] = m
    end
    # stored in an abstract field, so every setting shares this one box
    sampling = Ref{ContactSamplingMethod}(default_sampling)
    nsettings[1] = length(container_vec) + 1
    cumsum!(nsettings, nsettings)
    resize!(container_vec, nsettings[end] - 1)

    Threads.@threads for c in eachindex(chunks)
        @inbounds _construct_settings_chunk!(container_vec, members, starts, ids, settingtype, member_scales, sampling, flat,
            chunks[c], nsettings[c])
    end
    return nothing
end

# Builds the settings of `ids[ks]` from `container_vec[at]`, setting their scale bounds.
function _construct_settings_chunk!(container_vec::Vector, members::Vector{Individual}, starts::Vector{Int32},
        ids::AbstractVector{Int32}, settingtype::Type{T}, member_scales::Union{Nothing, Vector{Float16}},
        sampling::Base.RefValue{ContactSamplingMethod}, flat::Union{Nothing, FlatSettingPool}, ks::UnitRange{Int},
        at::Int) where {T <: Setting}
    @inbounds for k in ks
        lo = Int(starts[k])
        hi = Int(starts[k + 1]) - 1
        hi < lo && continue
        sid = ids[k]

        bound = 1.0f0
        if member_scales !== nothing
            for pos in lo:hi
                bound = max(bound, Float32(member_scales[pos]))
            end
        end

        setting = _make_setting(settingtype, sid, members, lo, hi, flat, sampling[])
        hasfield(T, :scale_bound) && (setting.scale_bound = bound)
        container_vec[at] = setting
        at += 1
    end
    return nothing
end

_new_flat_pool(::Type{<:FlatSetting}, n::Int) = FlatSettingPool(Vector{Individual}(undef, n))
_new_flat_pool(::Type{<:Setting}, ::Int) = nothing

# A setting holding `members[lo:hi]`: at those same positions of the flat pool, which `members`
# is, or in a vector of its own.
_make_setting(::Type{T}, sid::Int32, ::Vector{Individual}, lo::Int, hi::Int,
        flat::FlatSettingPool, csm::ContactSamplingMethod) where {T <: Setting} =
    T(id = sid, flat_pool = flat, offset = lo, len = hi - lo + 1, contact_sampling_method = csm)

_make_setting(::Type{T}, sid::Int32, members::Vector{Individual}, lo::Int, hi::Int,
        ::Nothing, csm::ContactSamplingMethod) where {T <: Setting} =
    T(id = sid, individuals = members[lo:hi], contact_sampling_method = csm)

# Counting sort of one type's entries by setting: setting `ids[k]` gets
# `members[starts[k]:(starts[k + 1] - 1)]` in individual and plan order, with `k = searchsortedfirst(ids, sid)`.
# `parts[c]` holds chunk `c`'s setting ids and is overwritten; `owners[c]` and `slots[c]` hold each entry's
# index in `inds` and plan slot. Also sets member indices, and `member_scales` by position if given.
# Only the passes that fix the order run serially.
function _place_members!(members::Vector{Individual}, starts::Vector{Int32}, ids::AbstractVector{Int32},
        parts::Vector{Vector{Int32}}, owners::Vector{Vector{Int32}}, slots::Vector{Vector{Int32}},
        member_scales::Union{Nothing, Vector{Float16}}, plans::AbstractActivityPlanStore, inds::Vector{Individual})
    # each entry's setting id becomes its setting's position; each setting's member count, one
    # position ahead, is summed into each setting's first position
    @inbounds for part in parts, j in eachindex(part)
        k = searchsortedfirst(ids, part[j])
        part[j] = k
        starts[k + 1] += 1
    end
    starts[1] = 1
    cumsum!(starts, starts)
    # each entry's setting position becomes its place in `members`; each start advances past its
    # entries, ending on the next setting's start
    @inbounds for part in parts, j in eachindex(part)
        k = part[j]
        part[j] = starts[k]
        starts[k] += 1
    end
    # so move every start back by one setting
    @inbounds for k in (length(starts) - 1):-1:2
        starts[k] = starts[k - 1]
    end
    starts[1] = 1
    # the chunks place their entries in parallel, reading the entries in slot order and no individual
    Threads.@threads for c in eachindex(parts)
        part, part_owners, part_slots = parts[c], owners[c], slots[c]
        @inbounds for j in eachindex(part)
            pos = Int(part[j])
            e = plans.entries[part_slots[j]]
            members[pos] = inds[part_owners[j]]
            plan_set_member_index!(plans, Int(part_slots[j]), pos - Int(starts[searchsortedfirst(ids, setting_id(e))]) + 1)
            member_scales === nothing || (member_scales[pos] = entry_scale(e))
        end
    end
    return nothing
end

"""
    settings_from_population(population::Population, global_setting::Bool = false)

Creates all settings defined by the attributes of the individuals inside a given population.
Return a dictionary with all known concrete setting types as keys and a vector of created
settings. Throws if the population's settings were built before, as by another `Simulation`.
"""
function settings_from_population(population::Population, global_setting::Bool = false)::Tuple{SettingsContainer, Dict}
    # the plans hold the first build's member positions, which a second build would overwrite
    activity_plans(population).indexed && throw(ArgumentError(
        "the settings of this population were built already, e.g. by another Simulation; pass each Simulation a new Population or a `deepcopy`"))
    # Set keys for every concrete type of Setting
    settings = SettingsContainer()
    renaming = Dict()
    default_sampling = ContactparameterSampling(0)

    inds = individuals(population)

    # chunks of individuals every type scans its entries in
    chunks = _thread_chunks(eachindex(inds))

    # the GlobalSetting has no plan entries, so it is built here
    global_setting && _build_global_setting!(settings, inds, default_sampling)
    # only the types the plans name; container-type entries are ignored, as no leaf holds them
    for tidx in _present_setting_types(activity_plans(population), inds, chunks)
        T = setting_type_from_index(tidx)
        _holds_entries(T) && _settings_for_type!(settings, renaming, T, population, inds, chunks, default_sampling)
    end

    return settings, renaming
end

# The type indices of the individuals' plan entries, ascending.
function _present_setting_types(plans::AbstractActivityPlanStore, inds::Vector{Individual},
                                chunks::Vector{UnitRange{Int}})
    seen = [falses(typemax(UInt8)) for _ in chunks]
    Threads.@threads for c in eachindex(chunks)
        s = seen[c]
        @inbounds for i in chunks[c], slot in plan_slots(plans, inds[i])
            s[setting_type_index(plans.entries[slot])] = true
        end
    end
    return UInt8.(findall(reduce(.|, seen; init = falses(typemax(UInt8)))))
end

# The GlobalSetting holds every individual under the constant id; nobody carries a plan entry
# for it. An empty population gets none, as when it was built from pairs.
function _build_global_setting!(settings, inds::Vector{Individual}, default_sampling)
    isempty(inds) && return nothing
    add_type!(settings, GlobalSetting)
    add!(settings, GlobalSetting(id = GLOBAL_SETTING_ID, individuals = copy(inds),
        contact_sampling_method = default_sampling))
    return nothing
end

# Errors unless the GlobalSetting holds each member at its position in the population, which
# `_global_position` relies on. Only deaths move members later, recorded in `moved_positions`, so the
# Simulation constructor checks once.
function _check_global_positions(pop::Population, cntnr)
    gs = get(cntnr.settings, GlobalSetting, nothing)
    (gs === nothing || isempty(gs)) && return nothing
    for (k, ind) in enumerate(individuals((gs::Vector{GlobalSetting})[1]))
        _individual_index(pop, id(ind)) == k || error(
            "the GlobalSetting does not hold the population in its order: individual $(id(ind)) is at position $k")
    end
    return nothing
end


# Collects each type-`T` entry in `r`, in individual and plan order: its setting id into `sids`, its
# individual's index in `inds` into `owners` and its slot into `slots`. Returns the smallest and largest id.
function _collect_setting_ids!(sids::Vector{Int32}, owners::Vector{Int32}, slots::Vector{Int32},
                               plans::AbstractActivityPlanStore, inds::Vector{Individual},
                               r::UnitRange{Int}, ::Type{T}) where {T <: Setting}
    # most types hold at most one entry per individual
    sizehint!(sids, length(r))
    sizehint!(owners, length(r))
    sizehint!(slots, length(r))
    min_id = typemax(Int32)
    max_id = typemin(Int32)
    @inbounds for i in r, slot in plan_slots(plans, inds[i], T)
        sid = setting_id(plans.entries[slot])
        push!(sids, sid)
        push!(owners, Int32(i))
        push!(slots, Int32(slot))
        min_id = min(min_id, sid)
        max_id = max(max_id, sid)
    end
    return min_id, max_id
end

"""
    _settings_for_type!(settings, renaming, ::Type{T}, population, inds, chunks, default_sampling) where {T <: Setting}

Function barrier for the per-type body of [`settings_from_population`](@ref), keeping the
per-individual loops type-stable and allocation-free.
"""
function _settings_for_type!(
    settings,
    renaming::Dict,
    ::Type{T},
    population::Population,
    inds::Vector{Individual},
    chunks::Vector{UnitRange{Int}},
    default_sampling
) where {T <: Setting}

    plans = activity_plans(population)

    # chunks collect their entries in parallel, three Int32 per entry, so later passes read no individual
    parts = [Int32[] for _ in chunks]
    owners = [Int32[] for _ in chunks]
    slots = [Int32[] for _ in chunks]
    min_ids = fill(typemax(Int32), length(chunks))
    max_ids = fill(typemin(Int32), length(chunks))
    Threads.@threads for c in eachindex(chunks)
        @inbounds min_ids[c], max_ids[c] = _collect_setting_ids!(parts[c], owners[c], slots[c], plans, inds, chunks[c], T)
    end

    valid_count = sum(length, parts)
    valid_count == 0 && return
    min_id = minimum(min_ids)
    max_id = maximum(max_ids)
    id_range = Int64(max_id) - Int64(min_id) + 1
    # every id from the smallest to the largest, or only those in use if they lie far apart
    ids = id_range <= valid_count * 5 ? (min_id:max_id) : unique!(sort!(reduce(vcat, parts)))

    # settings no container holds share one pool, which the members are laid out in directly
    flat = _new_flat_pool(T, valid_count)
    members = flat === nothing ? Vector{Individual}(undef, valid_count) : flat.members
    starts = zeros(Int32, length(ids) + 1)
    # the members' scales by position, needed only for a scale bound above 1
    member_scales = hasfield(T, :scale_bound) && _type_scale_bound(plans, setting_type_index(T)) > 1 ?
        Vector{Float16}(undef, valid_count) : nothing
    if !hasfield(T, :scale_bound) && _type_scale_bound(plans, setting_type_index(T)) > 1
        for part in slots, slot in part
            _check_scale_field(T, entry_scale(@inbounds plans.entries[slot]))
        end
    end
    _place_members!(members, starts, ids, parts, owners, slots, member_scales, plans, inds)

    add_type!(settings, T)
    # the container stores its vectors as `Vector`; asserting the concrete type keeps the call static
    setting_vec = get(settings, T)::Vector{T}

    construct_and_add_settings!(setting_vec, members, starts, ids, T, member_scales, flat, default_sampling)
    # registered so `repack_dirty_pools!` can compact it
    flat === nothing || (settings.flat_pools[T] = flat)

    # Sort the vector of settings by ID and check if the ids are continuous and start from 1
    if !isempty(setting_vec) && (setting_vec[1].id != 1 || setting_vec[end].id != length(setting_vec))
        @warn "Setting ids of type $(T) are not continuous or do not start from 1. Ids will be reassigned, containers might not be correctly linked."

        type_renaming = Dict{Int32, Int32}()
        renaming[T] = type_renaming

        # every slot is found under the old ids first: a new id may equal an old one a member still holds
        slots = [Int[plan_slot(plans, individual, T, setting.id) for individual in individuals(setting)] for setting in setting_vec]
        for (i, setting) in enumerate(setting_vec)
            type_renaming[setting.id] = i
            setting.id = i
            for slot in slots[i]
                slot != 0 && plan_set_setting_id!(plans, slot, Int32(i))
            end
        end
    end

    return
end
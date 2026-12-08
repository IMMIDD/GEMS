export sample_contacts!, sample_contacts
export create_contact_sampling_method
export membership_changed!

"""
    sample_contacts!(indivs::Vector{Individual}, contact_sampling_method::ContactSamplingMethod, setting::Setting, individual_index::Int, present_inds::Vector{Individual}, tick::Int16, replace::Bool, rng::Xoshiro)

    Fallback: determine which keyword-based method  a user defined (mutating or non-mutating) and routes the internal positional call accordingly.
"""
function sample_contacts!(
    indivs::Vector{Individual},
    csm::ContactSamplingMethod,
    setting::Setting,
    individual_index::Int,
    present_inds::Vector{Individual},
    tick::Int16,
    replace::Bool,
    rng::Xoshiro
)
    # mutating keyword method
    if hasmethod(sample_contacts!, Tuple{Vector{Individual}, typeof(csm), Setting, Int, Vector{Individual}, Int16})
        return sample_contacts!(indivs, csm, setting, individual_index, present_inds, tick; replace=replace, rng=rng)

    # non-mutating keyword method
    elseif hasmethod(sample_contacts, Tuple{typeof(csm), Setting, Int, Vector{Individual}, Int16})
        new_contacts = sample_contacts(csm, setting, individual_index, present_inds, tick; replace=replace, rng=rng)
        append!(indivs, new_contacts)
        return indivs
        
    # if they defined neither, throw error
    else
        error("Currently, no specific implementation of this function is known. Please provide a method for type: $(typeof(csm))")
    end
end

"""
    sample_contacts!(indivs::Vector{Individual}, random_sampling_method::RandomSampling, setting::Setting, individual_index::Int, present_inds::Vector{Individual}, tick::Int16, replace::Bool, rng::Xoshiro)

Sample exactly 1 random contact from the individuals in `setting`. 
The `indivs` buffer is expected to be empty on entry and will be filled with the sampled contacts in-place.
"""
function sample_contacts!(indivs::Vector{Individual}, random_sampling_method::RandomSampling, setting::Setting, individual_index::Int, present_inds::Vector{Individual}, tick::Int16, replace::Bool, rng::Xoshiro)
    if isempty(present_inds)
        throw(ArgumentError("No Individual is present in $setting. Please provide a Setting, where at least 1 Individual is present!"))
    end

    offset = gems_rand(rng, 1:length(present_inds) -1 )
    contact_index = mod(individual_index + offset - 1, length(present_inds)) + 1
    push!(indivs, present_inds[contact_index])  
end


"""
    sample_contacts!(indivs::Vector{Individual}, contactparameter_sampling::ContactparameterSampling, setting::Setting, individual_index::Int, present_inds::Vector{Individual}, tick::Int16, replace::Bool, rng::Xoshiro)

Sample random contacts based on a Poisson-Distribution spread around `contactparameter_sampling.contactparameter`.
The `replace` parameter determines whether contacts are sampled with replacement (`true`) or without replacement (`false`).
The `indivs` buffer is expected to be empty on entry and will be filled with the sampled contacts in-place.
"""
function sample_contacts!(indivs::Vector{Individual}, contactparameter_sampling::ContactparameterSampling, setting::Setting, individual_index::Int, present_inds::Vector{Individual}, tick::Int16, replace::Bool, rng::Xoshiro)
    if isempty(present_inds)
        throw(ArgumentError("No Individual is present in $setting. Please provide a Setting, where at least 1 Individual is present!"))
    end

    if length(present_inds) == 1
        return
    end

    # get number of contacts
    number_of_contacts = gems_rand(rng, Poisson(contactparameter_sampling.contactparameter))

    if replace
        resize!(indivs, number_of_contacts)
        # sample contacts
        @inbounds for i in 1:number_of_contacts
            offset = gems_rand(rng, 1:length(present_inds) - 1)
            contact_index = mod(individual_index + offset - 1, length(present_inds)) + 1
            indivs[i] = present_inds[contact_index]
        end
    else
        number_of_contacts = min(number_of_contacts, length(present_inds) - 1)
        resize!(indivs, number_of_contacts)

        gems_sample!(rng, @view(present_inds[1:end-1]), indivs; replace=false)
        for i = 1:length(indivs)
            if indivs[i] === present_inds[individual_index]
                indivs[i] = present_inds[end]
                break
            end
        end
    end
end

"""
    sample_contacts!(indivs::Vector{Individual}, contactparameter_sampling::AgeBasedContactSampling, setting::Setting, individual_index::Int, present_inds::Vector{Individual}, tick::Int16, replace::Bool, rng::Xoshiro)

Sample random contacts based on a spread around `contactparameter_sampling.contactparameter` with weighted sampling based on age distance.
The `indivs` buffer is expected to be empty on entry and will be filled with the sampled contacts in-place.
"""
function sample_contacts!(indivs::Vector{Individual}, contactparameter_sampling::AgeBasedContactSampling, setting::Setting, individual_index::Int, present_inds::Vector{Individual}, tick::Int16, replace::Bool, rng::Xoshiro)
    if isempty(present_inds)
        throw(ArgumentError("No Individual is present in $setting. Please provide a Setting, where at least 1 Individual is present!"))
    end

    if length(present_inds) == 1
        return
    end

    individual = present_inds[individual_index]

    # get sampling parameters
    expected_number_of_contacts = contactparameter_sampling.contactparameter
    if expected_number_of_contacts == 0.0
        return
    end
    
    interval = contactparameter_sampling.contact_matrix.interval_steps
    max_age = contactparameter_sampling.contact_matrix.aggregation_bound - 1
    orig_bin = (min(individual.age, max_age) ÷ interval) + 1
    contact_matrix::Matrix{Float64} = contactparameter_sampling.contact_matrix.data
    age_pyramid = contactparameter_sampling.age_pyramid
    
    # if age_pyramid is not ready compute it
    if size(age_pyramid)[1] == 0
        age_pyramid = zeros(size(contact_matrix)[1])
        for ind in present_inds
            interval_id = min(ind.age, max_age) ÷ interval + 1
            age_pyramid[interval_id] += 1
        end
        age_pyramid = age_pyramid ./ sum(age_pyramid)
        contactparameter_sampling.age_pyramid = age_pyramid
    end
    
    # get uniform sampling parameters
    # i.e. maximal probability from contact matrix and compute normalization factor
    w = age_pyramid' * contact_matrix[orig_bin, :]
    w = 1 / w
    m_max = maximum(contact_matrix[orig_bin, :])
    
    # first order sampling (i.e. uniform), qi is missing since we sample from population according to age distribution
    number_of_contacts = gems_rand(rng, Poisson(expected_number_of_contacts * w * m_max))
    if number_of_contacts < 1
        return
    end

    if replace
        # sample contacts 
        for i in 1:number_of_contacts
            offset = gems_rand(rng, 1:length(present_inds) - 1)
            contact_index = mod(individual_index + offset - 1, length(present_inds)) + 1
            push!(indivs, present_inds[contact_index])
        end
    else
        number_of_contacts = min(number_of_contacts, length(present_inds) - 1)
        resize!(indivs, number_of_contacts)

        # Added rng to this call!
        gems_sample!(rng, @view(present_inds[1:end-1]), indivs; replace=false)
        for i = 1:length(indivs)
            if indivs[i] === present_inds[individual_index]
                indivs[i] = present_inds[end]
                break
            end
        end
    end

    # Second order sampling (i.e. structural one)
    keep_count = 0
    for i = 1:length(indivs)
        candidate = indivs[i]
        dest_bin = (min(candidate.age, max_age) ÷ interval) + 1
        m = contact_matrix[orig_bin, dest_bin]
        
        if m > 0.0
            m = m / m_max # since we multiplied by m_max earlier
            r = gems_rand(rng)
            if r < m
                keep_count += 1
                indivs[keep_count] = candidate
            end
        end
    end
    
    # Shrink the indivs down to only the individuals that passed the probability check
    resize!(indivs, keep_count)
end

"""
    create_contact_sampling_method(config::Dict)

Creates a ContactSamplingMethod (CSM) struct using the details specified in the provided dictionary. 
The dictionary must contain the keys "type" where type corresponds to the 
name of the `ContactSamplingMethod` struct to be used.
Optionaly the Dict can have the key "parameters". These will be used, to construct the CSM defined by "type". When "type" doesn't have attributes, "parameters" can be ommited.
"""
function create_contact_sampling_method(config::Dict)       

    type_string = get(config, "type", "")
    gems_string = string(nameof(@__MODULE__))
    # we need to check the TF-name with and without the "GEMS.xxx" namespace
    # qualifier as the module name will be present if GEMS is imported as
    # a depenedncy into another module
    id = findfirst(x -> x == type_string || x == "$gems_string.$type_string", string.(_cached_subtypes(ContactSamplingMethod)))
    if isnothing(id)
        error("The provided type is not a valid subtype of $ContactSamplingMethod use '$(join(string.(_cached_subtypes(ContactSamplingMethod)), "', '", "' or '"))'!")
    end
    CSM_constructor = _cached_subtypes(ContactSamplingMethod)[id]

    # Convert the parameter keys to symbols for the use as keyword arguments
    # if no parameters are given, this evals to an empty Dict
    parameters = Dict(Symbol(k) => v for (k, v) in get(config, "parameters", Dict()))

    # when no parameters are given, the default constructor will be called
    return CSM_constructor(;parameters...)

end




"""
    sample_contacts(
        csm::ContactSamplingMethod, 
        setting::Setting, 
        individual_index::Int, 
        present_inds::Vector{Individual}, 
        tick::Int16,
        replace::Bool, 
        rng::Xoshiro
    )

Wrapper for non-mutating function
"""
function sample_contacts(
    csm::ContactSamplingMethod, 
    setting::Setting, 
    individual_index::Int, 
    present_inds::Vector{Individual}, 
    tick::Int16,
    replace::Bool, 
    rng::Xoshiro
)
    indivs = Vector{Individual}()
    sample_contacts!(indivs, csm, setting, individual_index, present_inds, tick, replace, rng)
    return indivs
end


"""
    sample_contacts(
        csm::ContactSamplingMethod, 
        setting::Setting, 
        individual_index::Int, 
        present_inds::Vector{Individual}, 
        tick::Int16; 
        replace::Bool = with_replacement(csm), 
        rng::Xoshiro = Xoshiro()
    )

Wrapper for non-mutating function and keyword arguments
"""
function sample_contacts(
    csm::ContactSamplingMethod, 
    setting::Setting, 
    individual_index::Int, 
    present_inds::Vector{Individual}, 
    tick::Int16; 
    replace::Bool = with_replacement(csm), 
    rng::Xoshiro = Xoshiro()
)
    indivs = Vector{Individual}()
    sample_contacts!(indivs, csm, setting, individual_index, present_inds, tick, replace, rng)
    return indivs
end

"""
    _member_setting(ind::Individual, sim::Simulation, ::Type{T}) where {T<:Setting}

Returns `ind`'s setting of type `T`, also for container types, or `nothing` if `ind` has none.
"""
function _member_setting(ind::Individual, sim::Simulation, ::Type{T}) where {T<:Setting}
    # a container's membership is that of the leaf setting type it is built from
    leaf = T
    while leaf <: ContainerSetting
        leaf = contains_type(leaf)
    end
    sid = setting_id(ind, leaf)
    sid == DEFAULT_SETTING_ID && return nothing
    return leaf === T ? setting(settingscontainer(sim), T, sid) : getsetting(ind, sim, T)
end

"""
    _sample_past_contacts(ind::Individual, sim::Simulation, settingtypes::Vector{DataType}, start_tick::Int16, end_tick::Int16, contact_filter)

Re-draws `ind`'s contacts in its settings of the given `settingtypes` at every tick from `start_tick` to `end_tick` where
`contact_filter(setting, tick)` holds, using today's memberships. Returns a `Dict` from each living contact's id to the last tick it was drawn.
"""
function _sample_past_contacts(ind::Individual, sim::Simulation,
        settingtypes::Vector{DataType}, start_tick::Int16, end_tick::Int16, contact_filter)
    last_contact = Dict{Int32, Int16}()
    buf = sim.contact_buffers[Threads.threadid()]
    for T in settingtypes
        s = _member_setting(ind, sim, T)
        isnothing(s) && continue
        _sample_past_contacts_in!(last_contact, buf, s.contact_sampling_method, s, ind, sim, start_tick, end_tick, contact_filter)
    end
    return last_contact
end

"""
    _sample_past_contacts_in!(last_contact::Dict{Int32, Int16}, buf::Vector{Individual}, csm::ContactSamplingMethod, s::Setting, ind::Individual, sim::Simulation, start_tick::Int16, end_tick::Int16, contact_filter)

Re-draws `ind`'s contacts in `s` for `_sample_past_contacts`, compiled per setting and sampling method type so the tick loop calls them statically.
"""
function _sample_past_contacts_in!(last_contact::Dict{Int32, Int16}, buf::Vector{Individual}, csm::ContactSamplingMethod,
        s::Setting, ind::Individual, sim::Simulation, start_tick::Int16, end_tick::Int16, contact_filter)
    members = individuals(s, sim)
    length(members) < 2 && return last_contact
    pos = findfirst(m -> m === ind, members)

    for t in start_tick:end_tick
        contact_filter(s, t) || continue
        empty!(buf)
        sample_contacts!(buf, csm, s, pos, members, t, with_replacement(csm), rng(sim))
        for c in buf
            dead(c) && continue
            last_contact[id(c)] = max(get(last_contact, id(c), t), t)
        end
    end
    return last_contact
end

"""
    membership_changed!(csm::ContactSamplingMethod, setting::Setting)

Signals that `setting`'s member list changed, so a sampling method can drop state derived
from it. Called by `add!` and `remove!`. No-op by default.
"""
membership_changed!(csm::ContactSamplingMethod, setting::Setting) = nothing

"""
    membership_changed!(csm::AgeBasedContactSampling, setting::Setting)

Drops the cached age pyramid; `sample_contacts!` refills it lazily.
"""
function membership_changed!(csm::AgeBasedContactSampling, setting::Setting)
    empty!(csm.age_pyramid)
    return nothing
end

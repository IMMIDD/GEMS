export ContactparameterSampling

"""
    ContactparameterSampling <: ContactSamplingMethod

Sample random contacts based on a Poisson-Distribution spread around `contactparameter`.
If provided with no parameter, `0` contacts are assumed. `replace = false` draws each contact at most once per
individual and tick, and `oversample` sets `oversampling` for it.
"""
struct ContactparameterSampling <: ContactSamplingMethod
    contactparameter::Float64
    replace::Bool
    oversample::Float32

    function ContactparameterSampling(contactparameter::Float64, replace::Bool = true, oversample::Real = 1)
        if contactparameter < 0
            throw(ArgumentError("'contactparameter' is $contactparameter, but the 'contactparameter' has to be non-negative!"))
        end
        oversample >= 1 || throw(ArgumentError("'oversample' is $oversample, but it has to be at least 1!"))

        return new(contactparameter, replace, oversample)
    end
    function ContactparameterSampling(contactparameter::Int64, replace::Bool = true, oversample::Real = 1)
        if contactparameter < 0
            throw(ArgumentError("'contactparameter' is $contactparameter, but the 'contactparameter' has to be non-negative!"))
        end
        oversample >= 1 || throw(ArgumentError("'oversample' is $oversample, but it has to be at least 1!"))

        return new(contactparameter, replace, oversample)
    end

    ContactparameterSampling(; contactparameter = 0, replace = true, oversample = 1) =
        ContactparameterSampling(contactparameter, replace, oversample)
end

# empty constructor calls constructor with 0 contacts
#ContactparameterSampling() = ContactparameterSampling(0)

"""
    sample_contacts!(indivs::Vector{Individual}, contactparameter_sampling::ContactparameterSampling, setting::Setting, individual_index::Int, members::AbstractVector{Individual}, tick::Int16, rng::Xoshiro)

Sample random contacts based on a Poisson-Distribution spread around `contactparameter_sampling.contactparameter`,
with replacement unless the method was built with `replace = false`.
The `indivs` buffer is expected to be empty on entry and will be filled with the sampled contacts in-place.
"""
function sample_contacts!(indivs::Vector{Individual}, contactparameter_sampling::ContactparameterSampling, setting::Setting, individual_index::Int, members::AbstractVector{Individual}, tick::Int16, rng::Xoshiro)
    if isempty(members)
        throw(ArgumentError("No Individual is present in $setting. Please provide a Setting, where at least 1 Individual is present!"))
    end

    if length(members) == 1
        return indivs
    end

    if contactparameter_sampling.replace
        # a Poisson number of contacts, each drawn on its own
        number_of_contacts = gems_rand(rng, Poisson(contactparameter_sampling.contactparameter))
        return sample_k_contacts!(indivs, contactparameter_sampling, setting, individual_index, members, tick, number_of_contacts, rng)
    end

    # get number of contacts
    number_of_contacts = gems_rand(rng, Poisson(contactparameter_sampling.contactparameter))
    number_of_contacts = min(number_of_contacts, length(members) - 1)
    resize!(indivs, number_of_contacts)

    gems_sample!(rng, @view(members[1:end-1]), indivs; replace=false)
    for i = 1:length(indivs)
        if indivs[i] === members[individual_index]
            indivs[i] = members[end]
            break
        end
    end
    return indivs
end

"""
    contact_rate(contactparameter_sampling::ContactparameterSampling, setting::Setting, individual_index::Int, members::AbstractVector{Individual}, tick::Int16)::Float64

Returns `contactparameter`, or 0 when nobody else is present.
"""
contact_rate(contactparameter_sampling::ContactparameterSampling, setting::Setting, individual_index::Int, members::AbstractVector{Individual}, tick::Int16)::Float64 =
    length(members) > 1 ? contactparameter_sampling.contactparameter : 0.0

"""
    contact_rate_bound(contactparameter_sampling::ContactparameterSampling)::Float64

Returns `contactparameter`.
"""
contact_rate_bound(contactparameter_sampling::ContactparameterSampling)::Float64 = contactparameter_sampling.contactparameter

"""
    with_replacement(contactparameter_sampling::ContactparameterSampling)::Bool

Returns `replace`.
"""
with_replacement(contactparameter_sampling::ContactparameterSampling)::Bool = contactparameter_sampling.replace

"""
    oversampling(contactparameter_sampling::ContactparameterSampling)::Float32

Returns `oversample`.
"""
oversampling(contactparameter_sampling::ContactparameterSampling)::Float32 = contactparameter_sampling.oversample

"""
    sample_k_contacts!(indivs::Vector{Individual}, contactparameter_sampling::ContactparameterSampling, setting::Setting, individual_index::Int, members::AbstractVector{Individual}, tick::Int16, k::Int, rng::Xoshiro)

Appends `k` contacts, each a uniform draw among everyone present but the individual.
"""
function sample_k_contacts!(indivs::Vector{Individual}, contactparameter_sampling::ContactparameterSampling, setting::Setting,
        individual_index::Int, members::AbstractVector{Individual}, tick::Int16, k::Int, rng::Xoshiro)
    n0 = length(indivs)
    resize!(indivs, n0 + k)
    @inbounds for i in 1:k
        offset = gems_rand(rng, 1:length(members) - 1)
        contact_index = mod(individual_index + offset - 1, length(members)) + 1
        indivs[n0 + i] = members[contact_index]
    end
    return indivs
end

# Every other member is equally likely, also without replacement, so a draw among those present can pick
# one uniformly (`_draw_present!`) and a call walks on to those present (`_walk_to_present!`)
@inline _knows_draw_weights(::ContactparameterSampling) = true
@inline _draw_weight(::ContactparameterSampling, ::Individual, ::Individual) = 1.0
@inline _draws_uniform_subsets(::ContactparameterSampling) = true

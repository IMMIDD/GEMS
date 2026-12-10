export RandomSampling

"""
    RandomSampling <: ContactSamplingMethod

Sample exactly one contact per individual inside a Setting. The sampling will be random.
`replace = false` merges a host's several draws above scale 1, so it meets each contact at most once per tick,
and `oversample` sets `oversampling` for it.
"""
struct RandomSampling <: ContactSamplingMethod
    replace::Bool
    oversample::Float32

    function RandomSampling(; replace::Bool = true, oversample::Real = 1)
        oversample >= 1 || throw(ArgumentError("'oversample' is $oversample, but it has to be at least 1!"))
        return new(replace, oversample)
    end
end

"""
    sample_contacts!(indivs::Vector{Individual}, random_sampling_method::RandomSampling, setting::Setting, individual_index::Int, members::AbstractVector{Individual}, tick::Int16, rng::Xoshiro)

Sample exactly 1 random contact from the individuals in `setting`. 
The `indivs` buffer is expected to be empty on entry and will be filled with the sampled contacts in-place.
"""
function sample_contacts!(indivs::Vector{Individual}, random_sampling_method::RandomSampling, setting::Setting, individual_index::Int, members::AbstractVector{Individual}, tick::Int16, rng::Xoshiro)
    if isempty(members)
        throw(ArgumentError("No Individual is present in $setting. Please provide a Setting, where at least 1 Individual is present!"))
    end

    offset = gems_rand(rng, 1:length(members) -1 )
    contact_index = mod(individual_index + offset - 1, length(members)) + 1
    push!(indivs, members[contact_index])
end

"""
    with_replacement(random_sampling_method::RandomSampling)::Bool

Returns `replace`.
"""
with_replacement(random_sampling_method::RandomSampling)::Bool = random_sampling_method.replace

"""
    oversampling(random_sampling_method::RandomSampling)::Float32

Returns `oversample`.
"""
oversampling(random_sampling_method::RandomSampling)::Float32 = random_sampling_method.oversample

# One uniform member per call, independent across calls, so its calls draw among those present
# (`_sample_repeated_scaled!`) and walk on to those present without replacement (`_walk_to_present!`)
@inline _knows_draw_weights(::RandomSampling) = true
@inline _draw_weight(::RandomSampling, ::Individual, ::Individual) = 1.0
@inline _draws_independently(::RandomSampling) = true
@inline _draws_uniform_subsets(::RandomSampling) = true

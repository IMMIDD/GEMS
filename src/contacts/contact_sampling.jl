export sample_contacts!, sample_contacts
export contact_rate, contact_rate_bound, sample_k_contacts!
export create_contact_sampling_method
export membership_changed!

###
### INTERFACE
###

"""
    sample_contacts!(indivs::Vector{Individual}, contact_sampling_method::ContactSamplingMethod, setting::Setting, individual_index::Int, members::AbstractVector{Individual}, tick::Int16, replace::Bool, rng::Xoshiro)

Fallback: determines which keyword-based method a user defined (mutating or non-mutating) and routes the internal positional call accordingly.
A sampler written against `Vector{Individual}` still works, via a deprecated path that copies.
"""
function sample_contacts!(
    indivs::Vector{Individual},
    csm::ContactSamplingMethod,
    setting::Setting,
    individual_index::Int,
    members::AbstractVector{Individual},
    tick::Int16,
    replace::Bool,
    rng::Xoshiro
)
    # probe with the type the setting actually supplied
    P = typeof(members)

    # mutating keyword method
    if _user_method(sample_contacts!, Tuple{Vector{Individual}, typeof(csm), Setting, Int, P, Int16}, 2)
        return sample_contacts!(indivs, csm, setting, individual_index, members, tick; replace=replace, rng=rng)

    # non-mutating keyword method
    elseif _user_method(sample_contacts, Tuple{typeof(csm), Setting, Int, P, Int16}, 1)
        new_contacts = sample_contacts(csm, setting, individual_index, members, tick; replace=replace, rng=rng)
        append!(indivs, new_contacts)
        return indivs

    # deprecated: sampler wants a Vector but we hold a view. Materialise and re-enter.
    elseif P !== Vector{Individual} && (
            _user_method(sample_contacts!, Tuple{Vector{Individual}, typeof(csm), Setting, Int, Vector{Individual}, Int16}, 2) ||
            _user_method(sample_contacts, Tuple{typeof(csm), Setting, Int, Vector{Individual}, Int16}, 1))
        @warn "$(typeof(csm)) types members as Vector{Individual}. Widen it to AbstractVector{Individual} to avoid a copy per call." maxlog=1
        return sample_contacts!(indivs, csm, setting, individual_index, collect(members), tick, replace, rng)

    # if they defined neither, throw error
    else
        error("Currently, no specific implementation of this function is known. Please provide a method for type: $(typeof(csm))")
    end
end

"""
    sample_contacts(
        csm::ContactSamplingMethod,
        setting::Setting,
        individual_index::Int,
        members::AbstractVector{Individual},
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
    members::AbstractVector{Individual},
    tick::Int16,
    replace::Bool,
    rng::Xoshiro
)
    indivs = Vector{Individual}()
    sample_contacts!(indivs, csm, setting, individual_index, members, tick, replace, rng)
    return indivs
end

"""
    sample_contacts(
        csm::ContactSamplingMethod,
        setting::Setting,
        individual_index::Int,
        members::AbstractVector{Individual},
        tick::Int16;
        replace::Bool = true,
        rng::Xoshiro = Xoshiro()
    )

Wrapper for non-mutating function and keyword arguments
"""
function sample_contacts(
    csm::ContactSamplingMethod,
    setting::Setting,
    individual_index::Int,
    members::AbstractVector{Individual},
    tick::Int16;
    replace::Bool = true,
    rng::Xoshiro = Xoshiro()
)
    return sample_contacts(csm, setting, individual_index, members, tick, replace, rng)
end

"""
    contact_rate(csm::ContactSamplingMethod, setting::Setting, individual_index::Int, members::AbstractVector{Individual}, tick::Int16)::Float64

The mean number of contacts `sample_contacts!` returns with `replace = true`. Defining it promises
that number is Poisson and its contacts are independent of each other and of their number, which
lets the simulation draw the number before it touches the setting.
"""
function contact_rate(csm::ContactSamplingMethod, setting::Setting, individual_index::Int, members::AbstractVector{Individual}, tick::Int16)::Float64
    error("$(typeof(csm)) defines no contact_rate. Was it set without `contact_sampling_method!(sim, setting, csm)`?")
end

"""
    contact_rate_bound(csm::ContactSamplingMethod)::Float64

An upper bound on `contact_rate` for any host, setting holding `csm` and tick. Defaults to `Inf`,
meaning `csm` defines no `contact_rate`.
"""
contact_rate_bound(csm::ContactSamplingMethod)::Float64 = Inf

"""
    sample_k_contacts!(indivs::Vector{Individual}, csm::ContactSamplingMethod, setting::Setting, individual_index::Int, members::AbstractVector{Individual}, tick::Int16, k::Int, rng::Xoshiro)

Appends exactly `k` contacts to `indivs`, each drawn as one of `sample_contacts!`'s with `replace = true`.
Defaults to keeping the first `k` of repeated `sample_contacts!` calls, which `contact_rate`'s promise makes
exact; define it to skip the discarded draws. A simulation draws each visit's contacts with it, and calls
it again for further candidates when some are absent.
"""
function sample_k_contacts!(indivs::Vector{Individual}, csm::ContactSamplingMethod, setting::Setting,
        individual_index::Int, members::AbstractVector{Individual}, tick::Int16, k::Int, rng::Xoshiro)
    k > 0 || return indivs
    rate = contact_rate(csm, setting, individual_index, members, tick)
    rate > 0 || error("$(typeof(csm)) has contact_rate 0 here, so it cannot draw $k contacts")
    # a method that keeps returning nobody has a wrong contact_rate
    limit = ceil(Int, 100 * k / rate) + 100
    draws = _contact_scratch()
    calls = 0
    while k > 0
        (calls += 1) > limit && error("$(typeof(csm)) returns fewer contacts than its contact_rate")
        sample_contacts!(empty!(draws), csm, setting, individual_index, members, tick, true, rng)
        n = min(k, length(draws))
        append!(indivs, view(draws, 1:n))
        k -= n
    end
    return indivs
end

"""
    membership_changed!(csm::ContactSamplingMethod, setting::Setting)

Signals that `setting`'s members or frame changed, so a sampling method can drop state derived
from them. Called when a container's frame is rebuilt, and by default for member edits and deaths. No-op by default.

Frames are rebuilt in parallel, so this can run for several settings at once. A method with
state must keep it per setting, as settings hold their own copy of a mutable method.
"""
membership_changed!(csm::ContactSamplingMethod, setting::Setting) = nothing

"""
    membership_changed!(csm::ContactSamplingMethod, setting::Setting, individual::Individual, delta::Int)

Signals that `individual` joined (`delta = 1`) or left (`delta = -1`) `setting`'s living members,
so a sampling method can update its state instead of dropping it. Defaults to `membership_changed!(csm, setting)`,
which a method with state must define anyway, as resets and frame rebuilds only signal that.
"""
membership_changed!(csm::ContactSamplingMethod, setting::Setting, individual::Individual, delta::Int) =
    membership_changed!(csm, setting)

"""
    create_contact_sampling_method(config::Dict)

Creates a ContactSamplingMethod (CSM) struct using the details specified in the provided dictionary.
The dictionary must contain the keys "type" where type corresponds to the
name of the `ContactSamplingMethod` struct to be used.
Optionally the Dict can have the key "parameters". These will be used to construct the CSM defined by "type". When "type" doesn't have attributes, "parameters" can be omitted.
"""
function create_contact_sampling_method(config::Dict)

    type_string = get(config, "type", "")
    gems_string = string(nameof(@__MODULE__))
    csm_types = _cached_subtypes(ContactSamplingMethod)
    type_names = string.(csm_types)
    # match with and without the "GEMS." prefix, which appears when GEMS is a dependency of another module
    id = findfirst(x -> x == type_string || x == "$gems_string.$type_string", type_names)
    if isnothing(id)
        error("The provided type is not a valid subtype of $ContactSamplingMethod use '$(join(type_names, "', '", "' or '"))'!")
    end
    CSM_constructor = csm_types[id]

    # Convert the parameter keys to symbols for the use as keyword arguments
    # if no parameters are given, this evals to an empty Dict
    parameters = Dict(Symbol(k) => v for (k, v) in get(config, "parameters", Dict()))

    # when no parameters are given, the default constructor will be called
    return CSM_constructor(;parameters...)

end


###
### SCALED SAMPLING
### Scales a setting's contacts by both parties' scales there, so every pair meets at `s_host * s_contact`
### times the unscaled rate. With `scale_bound` the largest scale there and `thin` the chance to keep a
### contact at all, a host:
### - draws contacts at `rate * s_host * scale_bound * thin`, with `rate` its sampler's (`_visit_rate`)
### - keeps each with the contact's scale over `scale_bound` (`_keep_contact`)
### A method with `contact_rate` draws that count at once, or thins one drawn before the setting was
### loaded at bounds on each factor. Any other is called `s_host * scale_bound` times, each thinned.
### A method with `contact_rate` picks each of those contacts among the members present instead, each
### present with its scale up to 1, so absent members leave their contacts to the others (`_sample_present!`).
###

"""
    sample_scaled_contacts!(contacts, draws, csm, setting, idx, members, tick, replace, rng, plans, cntnr,
        s_host, scale_bound; oversample = 1.0f0, thin = 1.0f0, drawn = DEFAULT_CONTACT_DRAW)

Samples the host's contacts in `setting` into `contacts`, scaled by the host's and each contact's
scale there. Draws nothing extra while every scale involved is 1.

# Parameters

- `contacts::Vector{Individual}`: Buffer the sampled contacts are written to, emptied first
- `draws::Vector{Individual}`: Scratch buffer for when the sampler has to be called more than once
- `csm::ContactSamplingMethod`: The setting's sampling method
- `setting::Setting`: Setting the host meets its contacts in
- `idx::Int`: The host's position in `members`
- `members::AbstractVector{Individual}`: The setting's living members, the host included
- `tick::Int16`: Current tick
- `replace::Bool`: Whether contacts are drawn with replacement
- `rng::Xoshiro`: Random number generator
- `plans::ActivityPlanStore`: Activity plans the contacts' scales are read from
- `cntnr::SettingsContainer`: Settings container, for scales in container settings
- `s_host::Float32`: The host's scale in `setting`
- `scale_bound::Float32`: Upper bound on any member's scale in `setting`, see `_scale_bound`
- `oversample::Float32`: Without replacement, calls the sampler this many times more to shrink the
  bias above scale 1, see `_sample_unique_scaled!`
- `thin::Float32`: Probability to keep each contact, on top of its scales
- `drawn::_ContactDraw`: Contacts drawn before the visit, which are thinned to the visit's rate.
  Drawing any ahead needs a method with `contact_rate` and `replace`
"""
function sample_scaled_contacts!(contacts::Vector{Individual}, draws::Vector{Individual},
        csm::ContactSamplingMethod, setting::Setting, idx::Int, members::AbstractVector{Individual},
        tick::Int16, replace::Bool, rng::Xoshiro, plans::ActivityPlanStore, cntnr::SettingsContainer,
        s_host::Float32, scale_bound::Float32; oversample::Float32 = 1.0f0, thin::Float32 = 1.0f0,
        drawn::_ContactDraw = DEFAULT_CONTACT_DRAW)
    r = s_host * scale_bound
    empty!(contacts)
    # a lone member could only meet itself
    (r == 0 || length(members) <= 1) && return contacts

    # a method with a contact rate: one count for the whole visit, at the visit's rate
    if replace && _has_contact_rate(csm)
        # a Poisson count, or the contacts drawn before the visit thinned to it
        rate = _visit_rate(contact_rate(csm, setting, idx, members, tick), s_host, scale_bound, thin)
        k = _drawn_ahead(drawn) ? _thinned_count(drawn.n, rate / drawn.rate_bound, rng) : gems_rand(rng, Poisson(rate))
        # each contact picked among those present, see `_sample_present!`
        return _sample_present!(contacts, draws, csm, setting, idx, members, tick, k, rng, plans, cntnr, scale_bound, _keep_contact)
    end
    # any other method is called as often as the scales say, so nothing can have been drawn ahead
    _drawn_ahead(drawn) && error("contacts were drawn before the visit for a $(typeof(csm)), which has no `contact_rate`; " *
        "set sampling methods during a simulation with `contact_sampling_method!(sim, setting, csm)`")

    # scales up to 1: one call, thinned by `r * thin`, then by each contact's scale
    if r <= 1
        _sample_thinned!(contacts, csm, setting, idx, members, tick, replace, rng, r * thin)
        return _thin_by_scale!(contacts, scale_bound, plans, setting, cntnr, rng)
    end

    # above 1 without replacement: calls merged so a contact is met once, see `_sample_unique_scaled!`
    replace ||
        return _sample_unique_scaled!(contacts, draws, csm, setting, idx, members, tick, rng, plans, cntnr, r, oversample, scale_bound, thin)

    # above 1 with replacement: `r` calls, see `_sample_repeated_scaled!`
    return _sample_repeated_scaled!(contacts, draws, csm, setting, idx, members, tick, rng, plans, cntnr, r, scale_bound, thin)
end

# A visit's contact rate, see the section header. Monotone in each factor, also after rounding, so
# bounds on the factors give a bound on the rate.
@inline _visit_rate(rate::Float64, s_host::Float32, scale_bound::Float32, thin::Float32) = rate * ((s_host * scale_bound) * thin)

# How many of `n` contacts are kept, each with probability `p`: the visit's rate over the one they were drawn at.
@inline function _thinned_count(n::Int, p::Float64, rng::Xoshiro)::Int
    p <= 1 || error("a visit's contact rate exceeds the bound its contacts were drawn at; change sampling methods " *
        "and scales during a simulation with `contact_sampling_method!(sim, ...)` and `set_scale!(sim, ...)`")
    # equal rates are common and need no draw
    p == 1 && return n
    return gems_rand(rng, Binomial(n, p))
end

# Without replacement a contact drawn by several calls is kept once, with their weights summed. Exact
# while `s_host * s_contact <= 1`; above that the keep probability caps at 1 and frequent contacts are
# met too rarely, a bias that `oversample` times the calls shrinks. Whole calls collect in `contacts`,
# the fractional last one in `draws`.
function _sample_unique_scaled!(contacts::Vector{Individual}, draws::Vector{Individual},
        csm::ContactSamplingMethod, setting::Setting, idx::Int, members::AbstractVector{Individual},
        tick::Int16, rng::Xoshiro, plans::ActivityPlanStore, cntnr::SettingsContainer,
        r::Float32, oversample::Float32, scale_bound::Float32, thin::Float32)
    total = r * oversample
    calls = floor(Int, total)
    frac = total - calls
    unit = 1.0f0 / oversample
    for _ in 1:calls
        empty!(draws)
        sample_contacts!(draws, csm, setting, idx, members, tick, false, rng)
        append!(contacts, draws)
    end
    empty!(draws)
    frac > 0 && sample_contacts!(draws, csm, setting, idx, members, tick, false, rng)
    # QuickSort needs no scratch buffer
    sort!(contacts; by = id, alg = QuickSort)
    sort!(draws; by = id, alg = QuickSort)

    # merge both sorted lists; kept contacts and unmatched draws compact in place
    kept = 0
    unmatched = 0
    j = 1
    i = 1
    while i <= length(contacts)
        c = contacts[i]
        w = unit
        while i < length(contacts) && contacts[i + 1] === c
            w += unit
            i += 1
        end
        while j <= length(draws) && id(draws[j]) < id(c)
            draws[unmatched += 1] = draws[j]
            j += 1
        end
        if j <= length(draws) && draws[j] === c
            w += frac * unit
            j += 1
        end
        _keep_unique_contact(c, w, thin, scale_bound, plans, setting, cntnr, rng) && (contacts[kept += 1] = c)
        i += 1
    end
    resize!(contacts, kept)
    for k in j:length(draws)
        draws[unmatched += 1] = draws[k]
    end
    for k in 1:unmatched
        _keep_unique_contact(draws[k], frac * unit, thin, scale_bound, plans, setting, cntnr, rng) && push!(contacts, draws[k])
    end
    return contacts
end

# With replacement: `r` calls, the last for the fraction beyond the whole ones, each thinned on its own
function _sample_repeated_scaled!(contacts::Vector{Individual}, draws::Vector{Individual},
        csm::ContactSamplingMethod, setting::Setting, idx::Int, members::AbstractVector{Individual},
        tick::Int16, rng::Xoshiro, plans::ActivityPlanStore, cntnr::SettingsContainer,
        r::Float32, scale_bound::Float32, thin::Float32)
    calls = floor(Int, r)
    frac = r - calls
    # samplers fill their buffer from the start, so each call draws into `draws`
    for call in 1:(calls + (frac > 0))
        f = call > calls ? frac : 1.0f0
        empty!(draws)
        _sample_thinned!(draws, csm, setting, idx, members, tick, true, rng, f * thin)
        append!(contacts, _thin_by_scale!(draws, scale_bound, plans, setting, cntnr, rng))
    end
    return contacts
end

# `k` contacts, each a member among those present, drawn as `csm` draws (`_draw_present!`). The visit's
# candidates come in one batch, the order `sample_k_contacts!` gives them. Presence is already drawn, so
# `keep` keeps a pick against the bound times its presence.
function _sample_present!(contacts::Vector{Individual}, draws::Vector{Individual}, csm::ContactSamplingMethod,
        setting::Setting, idx::Int, members::AbstractVector{Individual}, tick::Int16, k::Int, rng::Xoshiro,
        plans::ActivityPlanStore, cntnr::SettingsContainer, scale_bound::Float32, keep::K) where {K}
    sample_k_contacts!(empty!(draws), csm, setting, idx, members, tick, k, rng)
    for attempt in 1:k
        p = _draw_present!(contacts, draws, csm, setting, idx, members, tick, k - attempt + 1, rng, plans, cntnr)
        p > 0 || continue
        keep(contacts[end], scale_bound * p, plans, setting, cntnr, rng) || pop!(contacts)
    end
    return contacts
end

# Appends a member among those present, drawn as `csm` draws, to `contacts` and returns its presence, or 0 if
# nobody is. Takes candidates from the front of `draws`, refilled for the `open` attempts left, until one is
# present; after as many as there are others, counts the present out if `csm`'s weights are known.
function _draw_present!(contacts::Vector{Individual}, draws::Vector{Individual}, csm::ContactSamplingMethod,
        setting::Setting, idx::Int, members::AbstractVector{Individual}, tick::Int16, open::Int, rng::Xoshiro,
        plans::ActivityPlanStore, cntnr::SettingsContainer)::Float32
    key = UInt64(0)
    for _ in 2:length(members)
        isempty(draws) && sample_k_contacts!(draws, csm, setting, idx, members, tick, open, rng)
        c = popfirst!(draws)
        p = _presence(plans, c, setting, cntnr)
        present, key = _is_present(p, id(c), key, rng)
        if present
            push!(contacts, c)
            return p
        end
    end
    _knows_draw_weights(csm) || return 0.0f0
    # weighted reservoir sampling, with the same coins
    host = members[idx]
    pick = 0
    pick_presence = 0.0f0
    total = 0.0
    for (j, c) in enumerate(members)
        j == idx && continue
        w = _draw_weight(csm, host, c)
        w > 0 || continue
        p = _presence(plans, c, setting, cntnr)
        present, key = _is_present(p, id(c), key, rng)
        present || continue
        total += w
        if pick == 0 || gems_rand(rng) * total < w
            pick, pick_presence = j, p
        end
    end
    pick == 0 || push!(contacts, members[pick])
    return pick_presence
end

# Samples as `sample_contacts!` does, then keeps each contact with probability `p`
function _sample_thinned!(indivs::Vector{Individual}, csm::ContactSamplingMethod, setting::Setting, individual_index::Int,
        members::AbstractVector{Individual}, tick::Int16, replace::Bool, rng::Xoshiro, p::Float32)
    sample_contacts!(indivs, csm, setting, individual_index, members, tick, replace, rng)
    return _thin_uniformly!(indivs, p, rng)
end

# Keeps each of `indivs` independently with probability `p`, drawing nothing when `p >= 1`
function _thin_uniformly!(indivs::Vector{Individual}, p::Float32, rng::Xoshiro)
    p >= 1 && return indivs
    kept = 0
    for c in indivs
        gems_rand(rng) < p && (indivs[kept += 1] = c)
    end
    return resize!(indivs, kept)
end

# Keeps a drawn contact with its scale over `scale_bound`, if it can be contacted here
@inline function _keep_contact(c::Individual, scale_bound::Float32,
        plans::ActivityPlanStore, setting::Setting, cntnr::SettingsContainer, rng::Xoshiro)
    p = _membership_scale(plans, c, setting, cntnr) / scale_bound
    kept = p >= 1 || gems_rand(rng) < p
    return kept && can_be_contacted(c, setting)
end

# Keeps each of `contacts` with `_keep_contact`, compacting them in place
@inline function _thin_by_scale!(contacts::Vector{Individual}, scale_bound::Float32,
        plans::ActivityPlanStore, setting::Setting, cntnr::SettingsContainer, rng::Xoshiro)
    kept = 0
    for c in contacts
        _keep_contact(c, scale_bound, plans, setting, cntnr, rng) && (contacts[kept += 1] = c)
    end
    return resize!(contacts, kept)
end

# Keeps a contact drawn without replacement with `thin` times its capped keep probability
@inline function _keep_unique_contact(c::Individual, w::Float32, thin::Float32, scale_bound::Float32,
        plans::ActivityPlanStore, setting::Setting, cntnr::SettingsContainer, rng::Xoshiro)
    p = w * _membership_scale(plans, c, setting, cntnr) / scale_bound
    kept = p >= 1 ? (thin >= 1 || gems_rand(rng) < thin) : gems_rand(rng) < p * thin
    return kept && can_be_contacted(c, setting)
end

# The chance that `c` is present: its scale with closures ignored, up to 1
@inline _presence(plans::ActivityPlanStore, c::Individual, setting::Setting, cntnr::SettingsContainer) =
    min(_membership_scale(plans, c, setting, cntnr; ignore_closures = true), 1.0f0)

# Whether a member of presence `p` is present in the draw of `key`, and that key. A draw can reach the same
# member twice and must give the same answer both times: a fresh coin would give an absent member another
# chance and make picks proportional to scale. So the coin comes from the key and the member's id, which
# needs no record of who was asked. The key is drawn at the first coin needed (odd, as 0 means none yet),
# so presences of 0 and 1 cost no random number.
@inline function _is_present(p::Float32, id::Int32, key::UInt64, rng::Xoshiro)
    (p >= 1 || p <= 0) && return p >= 1, key
    key == 0 && (key = gems_rand(rng, UInt64) | 1)
    return Float32(_mix(key, id) >> 40) * 2.0f0^-24 < p, key
end


###
### INTERNALS
###

# Whether `f` has a method for `argtypes` on a concrete sampler type: a user's own, not GEMS' generic
# wrapper, which `hasmethod` alone also matches.
function _user_method(f, argtypes::Type{<:Tuple}, csm_pos::Int)
    hasmethod(f, argtypes) || return false
    sig = Base.unwrap_unionall(which(f, argtypes).sig)
    return sig.parameters[csm_pos + 1] !== ContactSamplingMethod
end

# A buffer the generic `sample_k_contacts!` reuses within each task, so it allocates once per task
_contact_scratch() = get!(() -> Individual[], task_local_storage(), :gems_contact_scratch)::Vector{Individual}

# Whether `csm` defines `contact_rate`, which a finite `contact_rate_bound` says
@inline _has_contact_rate(csm::ContactSamplingMethod) = isfinite(contact_rate_bound(csm))

# Whether GEMS knows how likely `csm` draws each member (`_draw_weight`), which lets a long draw among those
# present count them out (`_draw_present!`)
@inline _knows_draw_weights(::ContactSamplingMethod) = false


###
### PAST CONTACTS
### Re-draws an individual's contacts for contact tracing
###

"""
    _sample_past_contacts(ind::Individual, sim::Simulation, settingtypes::Vector{DataType}, start_tick::Int16, end_tick::Int16, contact_filter)

Re-draws `ind`'s contacts in each of its settings of the given `settingtypes`, at every tick from `start_tick` to `end_tick` before
`ind`'s death where `contact_filter(setting, tick)` holds. They are a plausible set, not a replay of the run. Returns a `Dict` from each
living contact's id to the last tick it was drawn.
"""
function _sample_past_contacts(ind::Individual, sim::Simulation,
        settingtypes::Vector{DataType}, start_tick::Int16, end_tick::Int16, contact_filter)
    last_contact = Dict{Int32, Int16}()
    # a death applies before that tick's transmission
    dead(ind) && (end_tick = min(end_tick, death(ind) - Int16(1)))
    start_tick > end_tick && return last_contact
    for T in settingtypes, sid in setting_ids(ind, T, sim)
        s = settings(sim, T)[sid]
        csm = contact_sampling_method(s)
        # the default method of a container draws nobody
        contact_rate_bound(csm) == 0 && continue
        _sample_past_contacts_in!(last_contact, csm, s, ind, sim, start_tick, end_tick, contact_filter)
    end
    return last_contact
end

"""
    _sample_past_contacts_in!(last_contact::Dict{Int32, Int16}, csm::ContactSamplingMethod, s::Setting, ind::Individual, sim::Simulation, start_tick::Int16, end_tick::Int16, contact_filter)

Re-draws `ind`'s contacts in `s` for `_sample_past_contacts`. A separate function, so that the tick loop knows the concrete types of `s` and `csm`.
"""
function _sample_past_contacts_in!(last_contact::Dict{Int32, Int16}, csm::ContactSamplingMethod,
        s::Setting, ind::Individual, sim::Simulation, start_tick::Int16, end_tick::Int16, contact_filter)
    members = _members_alive_at(s, start_tick, sim)
    length(members) < 2 && return last_contact
    # the window ends before `ind`'s death, so `ind` is on the list
    pos = findfirst(m -> m === ind, members)
    # a list other than the living members must not fill the cache this setting's method keeps for transmission
    if members isa Vector{Individual} || length(members) != _alive(s)
        csm = deepcopy(csm)
        membership_changed!(csm, s)
    end
    plans = activity_plans(sim)
    cntnr = settingscontainer(sim)
    # scales are read once, today, and closures are ignored: if a schedule switches entries off, an entry off
    # today counts as off for the whole window
    s_host = _membership_scale(plans, ind, s, cntnr; ignore_closures = true)
    scale_bound = _scale_bound(s)
    contacts = sim.contact_buffers[Threads.threadid()]
    draws = sim.draw_buffers[Threads.threadid()]

    for t in start_tick:end_tick
        contact_filter(s, t) || continue
        _draw_past_contacts_at!(contacts, draws, csm, s, pos, members, t, s_host, scale_bound, rng(sim), plans, cntnr)
        for c in contacts
            dead(c) && continue
            last_contact[id(c)] = max(get(last_contact, id(c), t), t)
        end
    end
    return last_contact
end

# Whether `m` was still alive at tick `t`.
@inline _alive_at(m::Individual, t::Int16) = !dead(m) || death(m) > t

# The members of leaf `s` alive at tick `t`. The dead follow the living, latest death first, so those alive
# at `t` are a prefix, returned as a view; a new vector if member edits after deaths broke that order.
function _members_alive_at(s::IndividualSetting, t::Int16, ::Simulation)
    members = individuals(s)
    n = length(members)
    k = _alive(s)
    while k < n && _alive_at(@inbounds(members[k + 1]), t)
        k += 1
    end
    # `add_member!` swaps a newcomer into the first dead slot
    any(m -> _alive_at(m, t), view(members, (k + 1):n)) || return view(members, 1:k)
    return [m for m in members if _alive_at(m, t)]
end

# The same for a container, keeping the first copy of anyone in two of its leaves.
function _members_alive_at(c::ContainerSetting, t::Int16, sim::Simulation)
    members = filter!(m -> _alive_at(m, t), individuals(c, sim))
    pool = _pool(c)
    (pool === nothing || pool.repeats > 0) && unique!(members)
    return members
end

# One tick's re-drawn contacts, into `contacts`. Follows `sample_scaled_contacts!` with `replace = true` and no thinning,
# except that it keeps contacts `can_be_contacted` would drop. A test holds the two together.
function _draw_past_contacts_at!(contacts::Vector{Individual}, draws::Vector{Individual}, csm::ContactSamplingMethod,
        s::Setting, pos::Int, members::AbstractVector{Individual}, t::Int16, s_host::Float32, scale_bound::Float32, rng::Xoshiro,
        plans::ActivityPlanStore, cntnr::SettingsContainer)
    empty!(contacts)
    r = s_host * scale_bound
    (r == 0 || length(members) <= 1) && return contacts

    if _has_contact_rate(csm)
        rate = _visit_rate(contact_rate(csm, s, pos, members, t), s_host, scale_bound, 1.0f0)
        k = gems_rand(rng, Poisson(rate))
        return _sample_present!(contacts, draws, csm, s, pos, members, t, k, rng, plans, cntnr, scale_bound, _keep_past_contact)
    end

    # `r` calls, the last for the fraction beyond the whole ones
    calls = floor(Int, r)
    frac = r - calls
    for call in 1:(calls + (frac > 0))
        empty!(draws)
        _sample_thinned!(draws, csm, s, pos, members, t, true, rng, call > calls ? frac : 1.0f0)
        append!(contacts, _keep_by_scale!(draws, scale_bound, plans, s, cntnr, rng))
    end
    return contacts
end

# As `_thin_by_scale!`, without `can_be_contacted`: keeps each of `contacts` with its scale over `scale_bound`
function _keep_by_scale!(contacts::Vector{Individual}, scale_bound::Float32,
        plans::ActivityPlanStore, s::Setting, cntnr::SettingsContainer, rng::Xoshiro)
    kept = 0
    for c in contacts
        p = _membership_scale(plans, c, s, cntnr; ignore_closures = true) / scale_bound
        (p >= 1 || gems_rand(rng) < p) && (contacts[kept += 1] = c)
    end
    return resize!(contacts, kept)
end

# As `_keep_contact`, without closures or `can_be_contacted`: keeps a re-drawn contact with its scale over `scale_bound`
@inline function _keep_past_contact(c::Individual, scale_bound::Float32,
        plans::ActivityPlanStore, s::Setting, cntnr::SettingsContainer, rng::Xoshiro)
    p = _membership_scale(plans, c, s, cntnr; ignore_closures = true) / scale_bound
    return p >= 1 || gems_rand(rng) < p
end


###
### INCLUDE SAMPLING METHODS
###

# The src/contacts/sampling_methods folder contains a dedicated file for each built-in
# contact sampling method. Files starting with "csm_" define a `ContactSamplingMethod`
# with its `sample_contacts!` method, and with `contact_rate` and `sample_k_contacts!` if its count is Poisson.

# include all Julia files from the "sampling_methods"-folder
include.(
    filter(
        contains(r".jl$"),
        readdir(_basefolder() * "/src/contacts/sampling_methods"; join=true)
    )
)

# Calls `f` with the sampling method as its concrete type for the built-in methods, so sampling
# compiles per method.
@inline function _with_sampling_method(f::F, csm::ContactSamplingMethod) where {F}
    csm isa ContactparameterSampling && return f(csm)
    csm isa RandomSampling && return f(csm)
    csm isa AgeBasedContactSampling && return f(csm)
    return f(csm)
end

# here, as the type comes with the include above. `_draw_weight(csm, host, c)` is how likely `csm`'s
# `sample_k_contacts!` draws `c` for `host`, relative to the other members.
@inline _knows_draw_weights(::ContactparameterSampling) = true
@inline _draw_weight(::ContactparameterSampling, ::Individual, ::Individual) = 1.0

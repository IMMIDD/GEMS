export DefaultHealthProgression

"""
    DefaultHealthProgression <: HealthProgression

Default host health policy: infections do not interact. Each infection contributes care and mortality
risk once, when it arrives, from the `HealthProfile` its progression category carries; contributions
superpose into the host's occupancy and mortality folds by earliest death, the two independent.

A host's occupancy is the union of what each infection demanded on its own, so two infections that
each demand a ward bed never escalate to ICU. Implement `calculate_health_progression!` for your own
`HealthProgression` to model interaction between co-active infections.

Health profiles are embedded on the progression categories and harvested into the `HealthProfileIndex` 
when the simulation is assembled.
"""
struct DefaultHealthProgression <: HealthProgression end

"""
    calculate_health_progression!(contributions::Vector{CareContribution}, individual::Individual, infections::InfectionRegistry, hp::DefaultHealthProgression, new_infection::InfectionState, index::HealthProfileIndex, tick::Int16, rng::Xoshiro)

Default combination: draws and contributes for `new_infection` only. An infection whose category
carries no profile contributes nothing.

Non-synergy is structural here rather than documented — a contribution is drawn without reference to
any other, so two infections that each demand a ward bed produce a host in a ward, never an
escalation. A custom policy implements this method for its own type; it receives every active
infection via `infections`, and `index` their profiles.
"""
function calculate_health_progression!(contributions::Vector{CareContribution}, individual::Individual,
        infections::InfectionRegistry, hp::DefaultHealthProgression, new_infection::InfectionState,
        index::HealthProfileIndex, tick::Int16, rng::Xoshiro)

    profile = _health_profile(index, new_infection)
    profile === nothing && return HealthOutcome()
    care, outcome = _with_profile(p -> calculate_health_profile(p, individual, new_infection, rng), profile,
        Tuple{CareContribution, HealthOutcome})
    care.hospital_admission >= 0 && push!(contributions, care)
    return outcome
end

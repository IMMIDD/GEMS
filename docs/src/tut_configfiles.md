# [7 - Advanced Parameterization](@id advanced)

The `Simulation()` function provides a large variety of optional arguments to parameterize models.
However, in some cases, you might want to change how disease progressions are calculated, how contacts are sampled, or how infections happen.
In those cases, we use so-called *[config files](@ref config-files)* to pass advanced parameterizations to the GEMS engine.
Config files are also useful to keep track of all your custom parameters in one file.
This tutorial shows you how what you can do with them.


## Using Config Files

Config files use the **\*.TOML** notation.
Since v0.7.0 it is also possible to load a configfile and pass additional arguments to the `Simulation()` function that override the configfile values.
Please look up the [config file](@ref config-files) documentation to learn how to construct config files.

If you have a config file, here's how you load it in GEMS:

```julia
using GEMS
sim = Simulation(configfile = "path/to/my/config-file.toml")
```


## Using Contact Matrices

The default simulation samples contacts at random from a person's associated settings.
For settings with a strong internal structure (e.g., `Household`s or `SchoolClass`es), this leads to a noticeable age-age coupling for within-setting contacts, as people who cohabit or attend the same school class tend to be of similar age.
For less structured settings (e.g., `Municipality`s), GEMS offers the option to use contact matrices, i.e., from the [POLYMOD](https://journals.plos.org/plosmedicine/article?id=10.1371/journal.pmed.0050074) study.

To use this feature, you need a `.txt` file with a space-separated `NxN` contact matrix (that sums up to 1.0)

!!! info "Example"
    The repository contains an [example folder](https://github.com/IMMIDD/GEMS/tree/main/examples/age-based-contact-sampling) with a contact matrix file and a working config file if you prefer to not parameterize everything in the code.

Here's an excerpt of a contact matrix:

```
1.809543958454122858e-01 1.754155024045680467e-01 ...
1.492398952058478501e-01 1.539522716226224552e-01 ...
...
```

In the simulations below, we compare the default model (that samples random contacts in all settings) and the custom scenario where we apply age-based sampling in the `GlobalSetting`.
This is the single setting that contains all individuals. 
The `GlobalSetting` is switched off by default as it has a significant impact on performance and is usually only used for code-testing purposes.
But here it does a good job visualizing the differences in the sampling methods.

```julia
using GEMS
default = Simulation(label = "default", global_setting = true)
contsamp = AgeBasedContactSampling(
        contactparameter = 1.0,
        interval = 5,
        contact_matrix_file = "examples/age-based-contact-sampling/age_group_contact.txt")
custom = Simulation(label = "custom global contacts", global_setting = true, global_setting_contacts = contsamp)
run!(default)
run!(custom)
rd_d = ResultData(default)
rd_c = ResultData(custom)
gemsplot([rd_d, rd_c], type = :AggregatedSettingAgeContacts)
```

**Plot**

```@raw html
<p align="center">
    <img src="../assets/tutorials/tut_advanced_age-sampling.png" width="80%"/>
</p>
```

If you compare the simulated contacts in the `GlobalSetting`, you see the difference between random sampling and the age-based sampling.
However it should be noted, that the input matrix that we provide in the example folder was computer-generated and not based on empirical data.
We do not recommend to use this for any real-world application.

If you want to use a config file, specify the use of the `AgeBasedContactSampling` method for your desired settings, and provide the average number of contacts (`contactparameter`), the age-group sizes in your contact data (`interval`), and the reference to the contact data file (`contact_matrix_file`).
The example below shows how to do that for the `GlobalSetting`.
If you are not comfortable with where to put this, [here's](@ref config-contact-sampling) the explanation on config file layouts.

```@TOML
### Settings section of the config file ###

[Settings.GlobalSetting]
    [Settings.GlobalSetting.contact_sampling_method]
            type = "AgeBasedContactSampling"
            [Settings.GlobalSetting.contact_sampling_method.parameters]
                contactparameter = 1.0
                interval = 5
                contact_matrix_file = "age_group_contact.txt"
```

!!! warning "Contact Matrix File Path"
    If you specify a relative path to your (`contact_matrix_file`) in your config file, it must be relative to your current working directory; not relative to the config file. Copy both files from the example folder directly into your current project root folder and it should work.



## [Custom Transmission Functions](@id custom-transmission)

GEMS' default configuration assumes that each contact yields the same probability to pass on an infection and previously infected individuals are immune.
However, in reality, transmission patterns might be much more complex.
Custom transmission functions can be used to integrate complex dynamics.

To use this feature, you need a custom `TransmissionFunction` struct and its accopanying `transmission_probability()` function that provides the rules of how transmission chances are being calculated.

Here's an example of a custom transmission struct and the required function.
First, import the `GEMS.transmission_probability` function.
Then define a new keyworded struct and make it inherit from `GEMS.TransmissionFunction`.
In this struct you can define any parameters as fields that you would like to pass via a config file.
In the example below, we want to differentiate transmission probability based on whether the contact happens in a household or in another setting.
We thus specify a `household_rate` and a `general_rate`.
An individual who was infected before shall have perfect immunity.
Now define the `transmission_probability()` function for the new type.
The transmission probability must return a value between `0` and `1` and is used to calculate the infection risk for each contact.
A value of `0` means, the agent cannot be infected (perfect immunity).
A value of `1` means, the agent will definitely be infected.
Make sure that the function has the exact signature as shown below were the first argument is the new `TransmissionFunction` struct, followed by the `infecter` individual, the `infected` individual, the `setting` both individuals are currently in, and the current `tick`.
All of these arguments can be used to determine the actual transmission probability.

```julia
using GEMS
using Parameters
import GEMS.transmission_probability

# define custom transmission struct
@with_kw mutable struct SettingRate <: GEMS.TransmissionFunction
    household_rate::Float64
    general_rate::Float64
end

# override transmission probability function for your struct
function GEMS.transmission_probability(transFunc::SettingRate,
    infecter::Individual, infected::Individual,
    setting::Setting, tick::Int16)::Float64

    # if the agent has already been infected (natural immunity)
    if number_of_infections(infected) > 0
        return 0.0
    end

    # if the contact setting is a household, return household_rate
    # and the general_rate otherwise
    return isa(setting, Household) ? transFunc.household_rate : transFunc.general_rate
end
```

Now, run a baseline simulation and one with your custom transmission function and plot the `:TickCasesBySetting`.
We should see a significant difference between the number of infections that happen within and outside households.

```julia
default = Simulation(label = "default")
tf = SettingRate(general_rate = 0.1, household_rate = 0.3)
custom = Simulation(label = "custom transmission", transmission_function = tf)
run!(default)
run!(custom)
rd_d = ResultData(default)
rd_c = ResultData(custom)
gemsplot([rd_d, rd_c], type = :TickCasesBySetting)
```

**Plot**

```@raw html
<p align="center">
    <img src="../assets/tutorials/tut_advanced_custom-transmission.png" width="80%"/>
</p>
```

If you want to use it in a config file, specify the use of the `SettingRate` method and provide the parameters as you defined them.
The example below shows the parameterization in a custom config file.
If you are not comfortable with where to put this, [here's](@ref config-contact-sampling) the explanation on config file layouts.

```@TOML
### Pathogen section of the config file ###

[Pathogens]
    [Pathogens.Covid19]
        [Pathogens.Covid19.transmission_function]
            type = "SettingRate"
            [Pathogens.Covid19.transmission_function.parameters]
                general_rate = 0.1
                household_rate = 0.3
```

!!! info "Example"
    The repository contains an [example folder](https://github.com/IMMIDD/GEMS/tree/main/examples/custom-transmission-function) with a working config file for the code snippet above.

## [Immunity & Waning](@id immunity-waning)

GEMS records when an individual recovers from an infection or gets vaccinated.
Each pathogen's `immunity_profile` turns these records into an immunity level between `0` and `100`.
The level scales every transmission probability by `1 - level/100`, so a level of `100` means the individual cannot be infected.
GEMS comes with four profiles:

- `FullImmunity` (default): immunity never wanes; recovery gives full protection, a vaccine dose its own [`peak`](@ref immunity-vaccines) (by default also full protection)
- `NoImmunity`: no protection at all, neither from recovery nor from vaccination
- `ExponentialWaning`: protection halves every `halflife` ticks, down to a `floor` (default `0`)
- `SigmoidalWaning`: protection stays high at first, then falls steeply around `halflife` ticks

In the waning profiles, natural immunity starts at `natural_peak` (default `100`) at recovery, so recovered individuals can also be only partly protected.
To use waning immunity, set the profile in the pathogen section of your config file:

```@TOML
### Pathogen section of the config file ###

[Pathogens]
    [Pathogens.Covid19]
        [Pathogens.Covid19.immunity_profile]
            type = "ExponentialWaning"
            [Pathogens.Covid19.immunity_profile.parameters]
                halflife = 90
                floor = 10
                natural_peak = 80
```

### [Protection against severe disease](@id immunity-severity)

The waning profiles keep a second curve for protection against severe disease, with its own `severity_natural_peak`, `severity_halflife` and `severity_floor`.
They default to their infection counterparts, so by default immunity protects against severe disease exactly as much as against infection.

Protection against severe disease counts per exposure, compared with unprotected individuals, like published vaccine effectiveness against hospitalisation.
It includes the severe cases that protection against infection already prevents, rather than adding to it.
Therefore, `severity_natural_peak` must be at least `natural_peak`, and where the severity curve falls below the infection curve, only the protection against infection counts.
GEMS reaches this protection by turning severe cases of protected individuals into `Mild` (else `Asymptomatic`) cases, whatever the progression assignment.

```@TOML
[Pathogens.Covid19.immunity_profile.parameters]
    halflife = 90
    natural_peak = 60
    severity_natural_peak = 90
    severity_halflife = 180
```

Here, a recovered individual is 60% protected against reinfection and 90% against a severe course, and protection against severe disease wanes half as fast.
There is no separate protection against death, so it equals the protection against severe disease.

### [Vaccines](@id immunity-vaccines)

Vaccines are set up in Julia, for example in a `Vaccinate` measure of an intervention strategy, or directly before a run.
Each `Vaccine` has its own `peak` (protection against infection, default `100`), `severity_peak` (protection against severe disease, default `peak`) and `buildup_duration` (ticks from a dose to its peak, default `0`).
The pathogen's immunity profile decides how this protection wanes afterwards; a repeat dose starts over at its peak rather than adding up.

```julia
flu_shot = Vaccine(id = 1, name = "Flu", target_pathogen_id = 1, peak = 40, severity_peak = 70, buildup_duration = 14)

# last season's vaccinations: negative ticks, given in tick order
for ind in individuals(sim)[1:2:end]
    vaccinate!(ind, sim, flu_shot, Int16(-120))
end
```

!!! tip "Choosing peaks"
    - `peak` is protection against any infection. Published effectiveness is mostly against symptomatic disease, which is higher, so using it as `peak` overstates protection against infection.
    - `severity_peak` is effectiveness against severe disease among all exposed individuals, not among the infected.
    - Take the values of all vaccines in a run from the same population, time window and variant.

### Custom immunity profiles

If none of the built-in profiles fit, you can write your own.
For this example, we want an individual to be fully immune for exactly 50 days after recovery.
Define a keyworded struct that inherits from `ImmunityProfile`, and a `calculate_immunity()` method for it that returns the immunity level at `tick`.
The `state` argument holds the individual's immunity records for the pathogen, e.g., the recovery tick in `state.natural_acquired_tick`, and `vaccine_protection` and `prev_vaccine_protection` the values of the vaccines of the current and the previous dose recorded in `state`, which this profile ignores.

```julia
using GEMS
using Parameters
using Random
import GEMS.calculate_immunity

# define custom immunity profile struct
@with_kw struct FixedWaning <: ImmunityProfile
    waning_time::Int64
end

# override immunity calculation for your struct
function GEMS.calculate_immunity(profile::FixedWaning, state::ImmunityState, vaccine_protection::VaccineProtection,
    prev_vaccine_protection::VaccineProtection, individual::Individual, tick::Int16, rng::Xoshiro)::Int8

    # no protection before the first recovery
    natural_immunity_active(state, tick) || return Int8(0)

    # full protection for waning_time ticks after recovery
    return tick - state.natural_acquired_tick < profile.waning_time ? Int8(100) : Int8(0)
end
```

Now, run a simulation with a pathogen that uses your profile:

```julia
p = Pathogen(name = "Covid19", immunity_profile = FixedWaning(waning_time = 50))
sim = Simulation(pathogen = p)
run!(sim)
rd = ResultData(sim)
gemsplot(rd)
```

Daily infections and the effective reproduction number should oscillate, as individuals become susceptible again 50 days after their recovery.

To use your profile in a config file, give its name as the `type` and its fields as `parameters`:

```@TOML
### Pathogen section of the config file ###

[Pathogens]
    [Pathogens.Covid19]
        [Pathogens.Covid19.immunity_profile]
            type = "FixedWaning"
            [Pathogens.Covid19.immunity_profile.parameters]
                waning_time = 50
```

A custom profile protects against severe disease as against infection, unless you also define `calculate_severity_immunity` with the same arguments.

For a curve that falls from a peak, inherit from `WaningImmunity` instead and only define `waning_level`, the level `elapsed` ticks after a recovery or dose reached `peak`.
GEMS then handles the vaccines' peaks and buildup, boosters, protection against severe disease and the combination of natural and vaccine immunity:

```julia
@with_kw struct LinearWaning <: WaningImmunity
    duration::Int16 = 365
end

GEMS.waning_level(profile::LinearWaning, peak::Int8, elapsed::Int16, state::ImmunityState, source::Symbol, rng::Xoshiro) =
    Int8(max(0, round(Int, peak * (1 - elapsed / profile.duration))))
```

!!! note "Deprecated"
    The older `calculate_immunity` form without `vaccine_protection` still works, but profiles that only define it ignore the vaccines' peaks and buildup.
    The `vaccine_buildup_duration` of `ExponentialWaning` and `SigmoidalWaning` is deprecated; set `buildup_duration` on the vaccine instead.
    Both will be removed in the next major release.

## Prior Immunity

By default, nobody is immune at the start of a simulation.
`PriorImmunity` gives part of the population natural immunity, as if they had recovered `ticks_ago` ticks before the start.
How much this protects depends on the pathogen's [immunity profile](@ref immunity-waning): with the default `FullImmunity`, these individuals cannot be infected at all, whatever `ticks_ago` is.

In the example below, 20% of children, 35% of adults under 65 and 50% of people aged 65 and older are fully immune.
Each of them recovered between 30 and 365 days before the start.

```julia
using GEMS
using Distributions

prior = PriorImmunity(
    age_groups = ["-17", "18-64", "65-"],
    fraction = [0.2, 0.35, 0.5],
    ticks_ago = Uniform(30, 365))

baseline = Simulation(label = "No Prior Immunity")
immune = Simulation(label = "Prior Immunity", prior_immunity = prior)
run!(baseline)
run!(immune)
rd_b = ResultData(baseline)
rd_i = ResultData(immune)
gemsplot([rd_b, rd_i])
```

**Plot**

```@raw html
<p align="center">
    <img src="../assets/tutorials/tut_advanced_prior-immunity.png" width="80%"/>
</p>
```

With prior immunity, the outbreak peaks later and much lower, and far fewer individuals get infected overall.

Leave out `age_groups` to use a single `fraction` for everyone, and set `ags` to limit the immunity to one region.
To combine several entries, e.g., one per pathogen, pass a vector of `PriorImmunity` objects.
`prior_immunity(rd)` returns the entries a simulation was started with.

In a config file, add a `[Simulation.PriorImmunity]` table, or one `[[Simulation.PriorImmunity]]` table per entry.
See the [config file reference](@ref config-files) for all parameters.

```@TOML
### Simulation section of the config file ###

[Simulation]
    [Simulation.PriorImmunity]
        age_groups = ["-17", "18-64", "65-"]
        fraction = [0.2, 0.35, 0.5]
        ticks_ago = { distribution = "Uniform", parameters = [30, 365] }
```


## Custom Disease Progression

Beyond the default progression categories (`Asymptomatic`, `Mild`, `Severe`, `Critical`, `Ward`, `ICU`, and `Fatal`), GEMS allows you to specify custom disese progressions.
To do that, you need to define two things:
- A struct for your new progression that inherits from `ProgressionCategory` and
- A `calculate_progression()` function that defines the actual progression for an individual

A disease progression only describes the *disease* timeline (when an individual becomes infectious, symptomatic, severe, and so on).
Host-level care and mortality (hospitalization, ICU, ventilation, death) are decided separately by a [`HealthProgression`](@ref custom-health-progression), covered in the next section.

A custom progression is useful when the timeline itself needs logic the built-in tracks can't express, such as correlated transition times. Below, a single incubation draw drives both symptom onset *and* recovery, so individuals who start slowly are also ill for longer.

```julia
using GEMS, Distributions, Random, Parameters
import GEMS.calculate_progression

# define disease progression category struct
@with_kw mutable struct CorrelatedProgression <: GEMS.ProgressionCategory
    exposure_to_symptom_onset::Distribution
    illness_length_factor::Float64
end

# define progression calculation function
function GEMS.calculate_progression(individual::Individual, tick::Int16, dp::CorrelatedProgression;
    rng::AbstractRNG = Random.default_rng())

    # draw the incubation period once ...
    incubation = gems_rand(rng, dp.exposure_to_symptom_onset)
    symptom_onset = tick + Int16(1) + incubation
    # ... and let it drive the illness length too: a slow start means a long illness
    recovery = symptom_onset + Int16(1) + round(Int16, dp.illness_length_factor * incubation)

    return DiseaseProgression(
        exposure = tick,
        infectiousness_onset = symptom_onset, # infectiousness begins with symptoms
        symptom_onset = symptom_onset,
        recovery = recovery)
end

# set up a disease progression instance
my_prog = CorrelatedProgression(
    exposure_to_symptom_onset = Poisson(4),
    illness_length_factor = 3.0) # each incubation day adds ~3 days of illness

p = Pathogen(name = "TestProgression", progressions = [my_prog])
sim = Simulation(pathogen = p)
run!(sim)
```

Every infection now follows this custom timeline, with illness length tied to each individual's incubation period rather than drawn independently.

To take part in [protection against severe disease](@ref immunity-severity), declare how severe your category is, e.g. `GEMS.severity_tier(::Type{CorrelatedProgression}) = :mild`.
The tiers are `:asymptomatic`, `:mild`, `:severe` and `:critical`.
Protection turns `:severe` and `:critical` cases into the pathogen's first `:mild` category, else its first `:asymptomatic` one; categories without a tier are neither turned milder nor a target.

!!! info "DiseaseProgression struct"
    The `calculate_progression()` needs to return a `DiseaseProgression` struct. This struct contains discrete values for the time points when an individual transitions from one disease state into another. These events are: `exposure`, `infectiousness_onset`, `symptom_onset`, `severeness_onset`, `critical_onset`, `critical_offset`, `severeness_offset`, and `recovery`. The `DiseaseProgression` struct does internal validity checks (e.g., to prevent an individual from reaching critical severity without first passing through severeness onset). Please look up the `DiseaseProgression` documentation.

## [Custom Health Progression](@id custom-health-progression)

Hospitalization, ICU, ventilation, and death are decided separately from the disease timeline, by a `HealthProgression`. Unlike a disease progression, it sees *all* of a host's active infections at once, so a co-infected host's outcome can be decided jointly rather than by whichever infection "wins".

A policy does not write the host's care directly. It contributes `CareContribution`s — intervals of demand — and the host occupies a care level for as long as any contribution demands it. Overlapping contributions therefore produce one continuous stay, and contributions separated by a gap produce two separate episodes.

Which profile an infection draws from is a separate question from how a host's infections combine. The profile comes from the progression category it was assigned; the combination is the `HealthProgression`. By default GEMS applies a `DefaultHealthProgression`, under which infections do not interact.

!!! tip "Per-pathogen health: inline health parameters"
    To give each pathogen its own care and mortality rates, write the health parameters straight into the `Severe`/`Critical` progression. GEMS harvests them into the simulation's `HealthProfileIndex`:
    ```julia
    Critical(...; hospital_probability = 0.9, hospital_to_icu_probability = 0.6, death_probability = 0.25)
    ```
    Pass `health = CriticalHealthProfile(...)` instead to keep them separate from the disease timings. A tier with no health of its own demands no hospitalization and causes no deaths; GEMS warns when that happens. See the [config reference](@ref config-files) for the config-file form.

To go further, you can replace the policy entirely. Suppose we want a share of `severe` cases to die *without* ever being hospitalized — because death is host-level, this belongs in a health progression, not a disease one. Define a struct that inherits from `GEMS.HealthProgression` and a `calculate_health_progression!()` method: it `push!`es its care demand onto `contributions` and returns the death it proposes.

The method is invoked once per arriving infection, and `new_infection` is the one that triggered it. `index` is the simulation's `HealthProfileIndex`: `GEMS._health_profile(index, infection)` gives the profile any infection carries, so a policy can draw the standard care for one and add to it. `DefaultHealthProgression`'s own method is the template to start from. Whether a host stays home is not part of the policy: GEMS draws it from the profile itself, so a custom policy cannot drop it. A custom `HealthProfile` keeps severe cases at home, unless it has fields named `symptomatic_homebound_probability` and `severe_homebound_probability`, which are then used instead.

!!! warning "Contribute only the increment"
    Contributions superpose and are never retracted, so a policy must contribute only what previous calls did not. Re-deriving the whole active set and contributing all of it again on every call leaves the host admitted for the rest of the run, and nothing detects it. The returned `HealthOutcome` is likewise this call's own contribution: GEMS folds it with the host's committed death (earliest wins), so returning an empty `HealthOutcome()` means "no mortality from this infection", not "cancel the scheduled death".

```julia
using GEMS, Distributions, Random, Parameters
import GEMS.calculate_health_progression!

# define custom health progression struct
@with_kw struct SevereWithDeathProgression <: GEMS.HealthProgression
    hospital_probability::Float64
    severeness_onset_to_hospital_admission::Union{Distribution, Real}
    hospital_admission_to_hospital_discharge::Union{Distribution, Real}
    death_probability::Float64
    severeness_onset_to_death::Union{Distribution, Real}
end

# override the health progression function for your struct. Every argument must be annotated:
# differing from the generic method only in `hp` is what keeps the override unambiguous
function GEMS.calculate_health_progression!(contributions::Vector{CareContribution},
    individual::Individual, infections::InfectionRegistry, hp::SevereWithDeathProgression,
    new_infection::InfectionState, index::HealthProfileIndex, tick::Int16, rng::Xoshiro)

    # a non-severe infection demands no host care
    new_infection.severeness_onset < 0 && return HealthOutcome()

    # nothing may be scheduled at or before the current tick
    onset = max(new_infection.severeness_onset, Int16(tick + 1))

    # a share of severe cases die (without any hospitalization) ...
    if gems_rand(rng) <= hp.death_probability
        death = round(Int16, onset + GEMS._rand_val(hp.severeness_onset_to_death, rng))
        return HealthOutcome(death = death, death_pathogen_id = new_infection.pathogen_id)

    # ... and a share are admitted to a normal ward
    elseif gems_rand(rng) <= hp.hospital_probability
        admission = round(Int16, onset +
            GEMS._rand_val(hp.severeness_onset_to_hospital_admission, rng))
        discharge = round(Int16, admission +
            GEMS._rand_val(hp.hospital_admission_to_hospital_discharge, rng))
        push!(contributions, CareContribution(CARE_HOSPITAL, admission, discharge))
    end

    return HealthOutcome()
end
```

`CareContribution(CARE_HOSPITAL, admission, discharge)` fills in every care level below the one you name, so contributing at `CARE_ICU` carries its ward cover automatically. To nest a short ICU stay inside a longer ward stay, use the keyword constructor instead.

To reason across a host's infections — coinfection synergy, say — iterate `each_infection(individual, infections)`. Two things to know when you do: it already includes `new_infection`, and a co-active infection's window may have started at or before `tick`, so clamp any overlap to `tick + 1` as above.

Now pass your policy to the `Simulation` via `health_progression`, reusing the built-in `Severe` progression so infections reach the severe state it reacts to:

```julia
sev = Severe(
    exposure_to_infectiousness_onset = Poisson(1),
    infectiousness_onset_to_symptom_onset = Poisson(1),
    symptom_onset_to_severeness_onset = Poisson(1),
    severeness_onset_to_severeness_offset = Poisson(7),
    severeness_offset_to_recovery = Poisson(4))

p = Pathogen(name = "SevereDisease", progressions = [sev])

hp = SevereWithDeathProgression(
    hospital_probability = 0.5, # 50% of severe cases are hospitalized
    severeness_onset_to_hospital_admission = Poisson(2),
    hospital_admission_to_hospital_discharge = Poisson(10),
    death_probability = 0.15,   # 15% of severe cases die, without hospitalization
    severeness_onset_to_death = Poisson(5))

sim = Simulation(pathogen = p, health_progression = hp)
run!(sim)
rd = ResultData(sim)
gemsplot(rd, type = :TickCases)
```

**Plot**

```@raw html
<p align="center">
    <img src="../assets/tutorials/tut_advanced_health-progression.png" width="60%"/>
</p>
```

The `deaths` series of the `:TickCases` plot now shows deaths from `severe` cases that never pass through the ICU. The `CareContribution` and `HealthOutcome` types are documented in the [Health Progression](@ref) API section.

As with the other custom types, you can also configure the policy from a config file via the top-level `[HealthProgression]` section:

```@TOML
### top-level HealthProgression section of the config file ###

[HealthProgression]
    type = "SevereWithDeathProgression"
    [HealthProgression.parameters]
        hospital_probability = 0.5
        death_probability = 0.15
        [HealthProgression.parameters.severeness_onset_to_hospital_admission]
            distribution = "Poisson"
            parameters = [2]
        [HealthProgression.parameters.hospital_admission_to_hospital_discharge]
            distribution = "Poisson"
            parameters = [10]
        [HealthProgression.parameters.severeness_onset_to_death]
            distribution = "Poisson"
            parameters = [5]
```

!!! warning "Module Visibility"
    As with custom transmission functions and progressions, if you define `SevereWithDeathProgression` in an external script or module, make sure it is loaded into your Julia environment *before* you initialize `Simulation(configfile = "config.toml")`. The TOML parser needs the struct definition to exist in the global scope to build it.

## Custom Progression Assignment

In GEMS, disease progressions are split into two concepts: the **Progression** (the timeline of the disease) and the **Progression Assignment** (the logic that decides which timeline an infected individual gets). 

While the default model uses an `AgeBasedProgressionAssignment` to distribute cases based on age groups, you might want to assign disease tracks based on other individual attributes, such as their vaccination status.

Here is how you can create a custom assignment method that protects vaccinated individuals from severe progressions.

!!! note "Built-in protection against severe disease"
    GEMS already has [protection against severe disease](@ref immunity-severity) that acts on top of every assignment.
    If your assignment reads immunity or vaccination status, like the one below, keep the severity parameters of the profile and the vaccines at their defaults, so that protection isn't counted twice.

First, define a struct inheriting from `ProgressionAssignmentFunction`. We use the `@with_kw` macro so we can easily pass parameters from a TOML file later.

```julia
using GEMS
using Parameters, Random

@with_kw struct VaccBasedAssignment <: ProgressionAssignmentFunction
    # Probability of an unvaccinated person getting a severe progression
    prob_severe_unvaxxed::Float64 = 0.3 
end
```

Next, extend the `GEMS.assign` function. This function takes the individual, your custom assignment struct, the simulation, the pathogen's id, the current tick, and a random number generator. It must return the `DataType` of the progression category the individual should be assigned to (e.g., returning the type `Mild`, not an instance of it).

```julia
function GEMS.assign(individual::Individual, pa::VaccBasedAssignment, sim::Union{Simulation, Nothing},
        pathogen_id::Int8, tick::Int16, rng::Xoshiro)
    
    # sim is nothing when infect! is called without a simulation
    if !isnothing(sim) && isvaccinated(individual, sim, pathogen_id)
        return Mild # Vaccinated individuals always get a mild track
    else
        # Unvaccinated individuals have a risk of severe progression
        if rand(rng) < pa.prob_severe_unvaxxed
            return Severe
        else
            return Mild
        end
    end
end
```

Finally, to use this in a simulation, you simply define it in your custom config file under the pathogen's `progression_assignment` block. We can overwrite the default value of our parameter.

```toml
[Pathogens.Covid19.progression_assignment]
    type = "VaccBasedAssignment"
    [Pathogens.Covid19.progression_assignment.parameters]
        prob_severe_unvaxxed = 0.5
```

When you load this config file using `sim = Simulation(configfile = "path/to/config.toml")`, GEMS will automatically apply your custom vaccination-based logic to every newly infected individual using your `assign` function. We can easily verify that our custom assignment works by running two scenarios: one baseline where no individuals are vaccinated, and one where we vaccinate the entire population before running.
The vaccine's `peak = 0` keeps it from protecting on its own, so only the assignment changes the outcome.

```julia
# Scenario 1: Baseline (0% Vaccinated)
sim_baseline = Simulation(configfile = "path/to/config.toml", label = "0% Vaccinated")

# Scenario 2: 100% Vaccinated
sim_vaxxed = Simulation(configfile = "path/to/config.toml", label = "100% Vaccinated")
marker = Vaccine(id = 1, name = "Marker", target_pathogen_id = id(first_pathogen(sim_vaxxed)), peak = 0)
foreach(i -> vaccinate!(i, sim_vaxxed, marker, Int16(0)), individuals(sim_vaxxed))

run!(sim_baseline)
run!(sim_vaxxed)

rd_baseline = ResultData(sim_baseline)
rd_vaxxed = ResultData(sim_vaxxed)

gemsplot([rd_baseline, rd_vaxxed], type = :ProgressionCategories, xticks = [1, 18], combined = :bylabel)
```

**Plot**

```@raw html
<p align="center">
    <img src="../assets/tutorials/tut_custom_progression_assignment.png" width="80%"/>
</p>
``` 

As expected, the right plot shows that the vaccinated population experiences entirely symptomatic tracks and is completely protected from the `Severe` progression category!

## Custom Individual Extensions

Sometimes a study needs per-agent attributes that go beyond what `Individual` provides by default. GEMS lets you add these without changing the core model by passing `ind_extension` to the `Population` or `Simulation` constructor.

When extension data lives in a separate table, pass it directly as `ind_extension`. Individuals whose ID is not present receive a zero-filled value with a warning:

```julia
using GEMS
using DataFrames

pop = Population(DataFrame(
    id = Int32.(1:100), 
    age = Int8.(rand(20:60, 100)),
    sex = Int8.(rand(0:1, 100))
))

ext_df = DataFrame(id = Int32.(1:100), my_custom_attribute = rand(Float32, 100))

sim = Simulation(population = pop, ind_extension = ext_df)

ind = individuals(population(sim))[1]
show(ind)
```

**Output**

```
Individual
  ID:                          1
  Age:                         40
  Sex:                         female
  ...
  my_custom_attribute:         0.07483196
```

Extension fields are also accessible and mutable directly:

```julia
ind.my_custom_attribute        # e.g. 0.07483196
ind.my_custom_attribute = 0.9
```

If the extension data is already part of your population DataFrame, you can name the columns directly instead:

```julia
using GEMS
using DataFrames

pop = Population(DataFrame(
    id = Int32.(1:100),
    age = Int8.(rand(20:60, 100)),
    sex = Int8.(rand(0:1, 100)),
    my_custom_attribute = rand(Float32, 100)
); ind_extension = [:my_custom_attribute])

sim = Simulation(population = pop)
```

When extension values need to be computed from individual attributes (for example, assigning a parameter based on age) pass an `ind_extension` factory function to the constructor. It receives each base individual and returns an extension struct:

```julia
using GEMS

mutable struct MyParams
    my_custom_attribute::Float32
end

sim = Simulation(ind_extension = ind -> MyParams(age(ind) > 60 ? 0.8 : 0.3))
```

Or, if you define the extension as a keyword struct (`@kwdef`), the factory can construct it with keyword arguments. This keeps the call readable when the struct has many fields:

```julia
using GEMS

@kwdef mutable struct MyParams
    my_custom_attribute_a::Float32
    my_custom_attribute_b::Float32 
end

sim = Simulation(ind_extension = ind -> 
    MyParams(
        my_custom_attribute_a = age(ind) > 60 ? 0.8 : 0.3, 
        my_custom_attribute_b = rand(Float32)
    )
)
```

Extension fields behave exactly like built-in fields regardless of how they were created. All existing GEMS functions that accept `::Individual` continue to work on extended individuals unchanged.

!!! warning "Extension names must not collide with core fields"
    Extension fields share the `Individual` property namespace, so their names must differ from
    the built-in fields (e.g. `sex`, `age`, `household`, `office`, `schoolclass`, …).
    Reusing a core name is rejected at load time with an explicit error (otherwise `ind.sex`
    would silently return the built-in attribute instead of your value, and the population could
    not be exported back to a `DataFrame`). Rename the offending column or struct field.

!!! warning "Custom field reads are type-unstable"
    Extension data is stored in a boxed `extensions` field (typed `Any`), so reading a custom field
    such as `ind.my_custom_attribute` is **type-unstable**. This is harmless in most code, but if you
    read custom fields in a hot loop it can noticeably slow a simulation. See below for how to recover
    full type stability.

In practice the boxed read is cheap in custom `transmission_probability` / `sample_contacts!` methods, which are already reached through dynamic dispatch, so a single boxed read adds negligible cost there.

If you do heavy per-contact computation on custom fields and want full type stability, recover it with a *function barrier*: read the extension once and dispatch on its concrete type.

```julia
import GEMS.transmission_probability

# thin outer method: hands the concrete extension to a specialized inner function
GEMS.transmission_probability(tf::MyTransFunc, pathogen_id, infecter::Individual,
        infectee::Individual, setting, tick, sim, rng) =
    _tp(tf, infecter.extensions, infectee.extensions, pathogen_id, setting, tick, sim, rng)

# inner method specializes on MyExt, so ea/eb field access is fully type-stable
_tp(tf::MyTransFunc, ea::MyExt, eb::MyExt, pathogen_id, setting, tick, sim, rng) = # ...
```

## Custom Start Conditions

coming soon ...

## [Custom Setting Types](@id custom-setting-types)

Besides households, offices, schools, and their containers, you can add setting types of your own.
The quickest way is a config file section: `[Settings.Gym]` declares a setting type called `Gym` (see [declaring setting types](@ref config-setting-types) in the config file documentation).
In Julia, this type is `DeclaredSetting{:Gym}`, which `declare_setting_type!("Gym")` also returns.
You can dispatch on it like on any other setting type, e.g. to give gyms a custom contact sampling method.

If your settings need fields of their own, define a struct instead.
It has to be a mutable subtype of `IndividualSetting` with a keyword constructor and these fields:

```julia
using GEMS

@kwdef mutable struct Gym <: IndividualSetting
    id::Int32
    individuals::Vector{Individual} = Individual[]
    contact_sampling_method::GEMS.ContactSamplingMethod = ContactparameterSampling(contactparameter = 1.0)
    ags::AGS = AGS()
    isopen::Bool = true
    deceased::Int32 = 0
    # fields of your own
    opening_hours::Int8 = 12
end
```

GEMS writes these fields itself: it renumbers `id` when it builds the settings, sets `isopen` when a measure opens or closes a setting, changes `individuals` when someone joins or leaves, and counts members who died in `deceased`, which keeps them out of the contacts.
Post-processing reads `ags` to locate infections.
One more field is optional: members can only have a contact `scale` above `1` if the struct has a `scale_bound::Float32` field.

You don't need to register a struct type.
A config section or a memberships file that names `Gym` finds it, and so does `assign_settings!` or a `SettingLayer` that uses it.
To choose the character it is logged with, add a `char` key to its config section or call `register_setting_type!(Gym; char = 'Y')` before using it.
If you add individuals to a new type during a run (e.g. in a `stepmod`), give it at least one member before the run starts.

!!! info "Declared type or struct?"
    A declared type stores its members in one array that all its settings share, like the built-in households, offices, and school classes.
    A struct keeps one vector per setting, which costs more memory when you have millions of small settings.
    Prefer a declared type unless you need extra fields.

Custom setting types are a bit slower than the built-in ones: GEMS looks up their settings at runtime, and, for members with a `scale` other than `1`, again for each time they are drawn.
Only the first twelve custom types get a fast lookup; for individuals who belong to further types, GEMS searches their settings at each lookup.
A tick processes custom types in the order of their names, so a simulation turns out the same whatever custom types earlier simulations of the same Julia session used.

## [Custom Contact Sampling](@id custom-contacts)

coming soon ...


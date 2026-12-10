import GEMS: _rand_val, get_progression, push_infection!, push_immunity!

# immunity that is fully readable but does not act on transmission, and one that acts at half
# strength. Defined here so their methods are visible to the testsets that call them directly.
struct SeverityOnlyImmunity <: GEMS.ImmunityProfile end
GEMS.calculate_immunity(::SeverityOnlyImmunity, s::ImmunityState, i::Individual, t::Int16, r::Xoshiro) =
    GEMS.immunity_active(s, t) ? Int8(100) : Int8(0)
GEMS.susceptibility_factor(::SeverityOnlyImmunity, level::Int8) = 1.0

struct HalfImmunity <: GEMS.ImmunityProfile end
GEMS.calculate_immunity(::HalfImmunity, s::ImmunityState, i::Individual, t::Int16, r::Xoshiro) =
    GEMS.immunity_active(s, t) ? Int8(100) : Int8(0)
GEMS.susceptibility_factor(::HalfImmunity, level::Int8) = 1.0 - 0.5 * level / 100.0

# custom waning shapes: one that loses a level per tick, and one that defines no shape
struct LinearWaning <: GEMS.WaningImmunity end
GEMS.waning_level(::LinearWaning, peak::Int8, elapsed::Int16, s::ImmunityState, source::Symbol, r::Xoshiro) =
    Int8(max(0, peak - elapsed))

struct ShapelessWaning <: GEMS.WaningImmunity end

# an assignment function that reads immunity, recording what it saw so tests can assert on it
const SEEN_OWN = Ref(Int8(-1))
const SEEN_OTHER = Ref(Int8(-1))

struct ImmunityAwareAssignment <: GEMS.ProgressionAssignmentFunction end

function GEMS.assign(ind::Individual, paf::ImmunityAwareAssignment,
        sim::Union{Simulation, Nothing}, pathogen_id::Int8, tick::Int16, rng::Xoshiro)
    SEEN_OWN[] = immunity_level(ind, sim, pathogen_id, tick)
    other = Int8(0)
    for s in GEMS.each_immunity(ind, sim)
        s.pathogen_id == pathogen_id && continue
        other = max(other, immunity_level(s, ind, sim, tick))
    end
    SEEN_OTHER[] = other
    return SEEN_OWN[] >= 50 || other >= 50 ? Asymptomatic : Mild
end

@testset "Pathogens" begin

    # building blocks for tests
    sim = Simulation(pop_size = 1000)

    # distributions
    poi1 = Poisson(1)
    poi2 = Poisson(2)
    poi3 = Poisson(3)
    poi4 = Poisson(4)
    poi5 = Poisson(5)
    poi7 = Poisson(7)
    poi10 = Poisson(10)
    poi15 = Poisson(15)
    poi20 = Poisson(20)

    # progressions
    pr_asymp = Asymptomatic(
        exposure_to_infectiousness_onset = poi2,
        infectiousness_onset_to_recovery = poi5
    )

    pr_mild = Mild(
        exposure_to_infectiousness_onset = poi2,
        infectiousness_onset_to_symptom_onset = poi1,
        symptom_onset_to_recovery = poi7
    )

    pr_sev = Severe(
        exposure_to_infectiousness_onset = poi2,
        infectiousness_onset_to_symptom_onset = poi1,
        symptom_onset_to_severeness_onset = poi2,
        severeness_onset_to_severeness_offset = poi3,
        severeness_offset_to_recovery = poi4
    )

    pr_crit = Critical(
        exposure_to_infectiousness_onset = poi1,
        infectiousness_onset_to_symptom_onset = poi1,
        symptom_onset_to_severeness_onset = poi1,
        severeness_onset_to_critical_onset = poi2,
        critical_onset_to_critical_offset = poi7,
        critical_offset_to_severeness_offset = poi3,
        severeness_offset_to_recovery = poi4
    )

    # progression assignment
    paf = RandomProgressionAssignment([Asymptomatic, Mild, Severe, Critical])

    # transmission function
    ctf = ConstantTransmissionRate(transmission_rate = 0.25)

    @testset "General" begin
        # passing
        p = Pathogen(
            name = "TestPathogen",
            id = 5,
            progressions = [pr_asymp, pr_mild, pr_sev, pr_crit],
            progression_assignment = paf,
            transmission_function = ctf,
        )
        @test name(p) == "TestPathogen"
        @test id(p) == 5
        @test length(progressions(p)) == 4
        @test get_progression(p, Asymptomatic) === pr_asymp
        @test get_progression(p, Mild) === pr_mild
        @test get_progression(p, Severe) === pr_sev
        @test get_progression(p, Critical) === pr_crit
        @test progression_assignment(p) === paf
        @test transmission_function(p) === ctf

        @testset "Pathogen type stability" begin
            base_prgs = [Asymptomatic(exposure_to_infectiousness_onset=0, infectiousness_onset_to_recovery=7)]

            for tf_ts in [
                ConstantTransmissionRate(transmission_rate=0.2),
                AgeDependentTransmissionRate(age_groups=["0-59", "60-"], transmission_rates=[0.2, 0.4]),
                CompositeTransmissionRate(ConstantTransmissionRate(transmission_rate=0.2), ViralInterferenceModifier())
            ]
                p_ts = Pathogen(id=1, name="TypeTest", progressions=base_prgs, transmission_function=tf_ts)
                @test isconcretetype(fieldtype(typeof(p_ts), :transmission_function))
            end

            tf_comb_ts = CompositeTransmissionRate(ConstantTransmissionRate(transmission_rate=0.2), ViralInterferenceModifier())
            @test isconcretetype(fieldtype(typeof(tf_comb_ts), :base))
            @test all(isconcretetype, fieldtype(typeof(tf_comb_ts), :modifiers).parameters)

            for ip_ts in [ConstantInfectiousness(), StagedInfectiousness()]
                p_ts = Pathogen(id=1, name="TypeTest", progressions=base_prgs, infectiousness_profile=ip_ts)
                @test isconcretetype(fieldtype(typeof(p_ts), :infectiousness_profile))
            end

            for im_ts in [FullImmunity(), NoImmunity(), ExponentialWaning(), SigmoidalWaning()]
                p_ts = Pathogen(id=1, name="TypeTest", progressions=base_prgs, immunity_profile=im_ts)
                @test isconcretetype(fieldtype(typeof(p_ts), :immunity_profile))
            end

            p_single_ts = Pathogen(id=1, name="TypeTest",
                progressions=[Asymptomatic(exposure_to_infectiousness_onset=0, infectiousness_onset_to_recovery=7)])
            prg_type_ts = fieldtype(typeof(p_single_ts), :progressions)
            @test all(isconcretetype, prg_type_ts.parameters)
        end

        # failing
        @test_throws ArgumentError Pathogen(name = "", id = 1)
        @test_throws ArgumentError Pathogen(name = "DoubleProgressions", id = 2, progressions = [pr_asymp, pr_asymp])

    end

    @testset "Progression Categories" begin
       
        # asymptomatic
        @test pr_asymp.exposure_to_infectiousness_onset === poi2
        @test pr_asymp.infectiousness_onset_to_recovery === poi5

        # mild
        @test pr_mild.exposure_to_infectiousness_onset === poi2
        @test pr_mild.infectiousness_onset_to_symptom_onset === poi1
        @test pr_mild.symptom_onset_to_recovery === poi7

        # severe
        @test pr_sev.exposure_to_infectiousness_onset === poi2
        @test pr_sev.infectiousness_onset_to_symptom_onset === poi1
        @test pr_sev.symptom_onset_to_severeness_onset === poi2
        @test pr_sev.severeness_onset_to_severeness_offset === poi3
        @test pr_sev.severeness_offset_to_recovery === poi4

        # critical
        @test pr_crit.exposure_to_infectiousness_onset === poi1
        @test pr_crit.infectiousness_onset_to_symptom_onset === poi1
        @test pr_crit.symptom_onset_to_severeness_onset === poi1
        @test pr_crit.severeness_onset_to_critical_onset === poi2
        @test pr_crit.critical_onset_to_critical_offset === poi7
        @test pr_crit.critical_offset_to_severeness_offset === poi3
        @test pr_crit.severeness_offset_to_recovery === poi4
        @test isnothing(pr_crit.health)

        # ward, icu, fatal: severe / critical course with their own timings, outcome fixed by their profile
        pr_ward = Ward(
            exposure_to_infectiousness_onset = poi2,
            infectiousness_onset_to_symptom_onset = poi1,
            symptom_onset_to_severeness_onset = poi2,
            severeness_onset_to_severeness_offset = poi10,
            severeness_offset_to_recovery = poi4,
            hospital_admission_to_hospital_discharge = poi10
        )
        pr_icu = ICU(
            exposure_to_infectiousness_onset = poi1,
            infectiousness_onset_to_symptom_onset = poi1,
            symptom_onset_to_severeness_onset = poi1,
            severeness_onset_to_critical_onset = poi1,
            critical_onset_to_critical_offset = poi10,
            critical_offset_to_severeness_offset = poi5,
            severeness_offset_to_recovery = poi2,
            icu_admission_to_icu_discharge = poi10
        )
        pr_fatal = Fatal(
            exposure_to_infectiousness_onset = poi1,
            infectiousness_onset_to_symptom_onset = poi1,
            symptom_onset_to_severeness_onset = poi1,
            severeness_onset_to_critical_onset = poi2,
            critical_onset_to_critical_offset = poi5,
            critical_offset_to_severeness_offset = poi1,
            severeness_offset_to_recovery = poi1,
            critical_onset_to_death = poi7
        )
        @test pr_ward.inner isa Severe && pr_ward.inner.severeness_onset_to_severeness_offset === poi10
        @test pr_ward.health isa WardHealthProfile
        @test pr_icu.inner isa Critical && pr_icu.inner.critical_onset_to_critical_offset === poi10
        @test pr_icu.health isa ICUHealthProfile
        @test pr_fatal.inner isa Critical && pr_fatal.inner.critical_onset_to_critical_offset === poi5
        @test pr_fatal.health isa FatalHealthProfile
        # the inner course carries no health of its own
        @test isnothing(pr_ward.inner.health) && isnothing(pr_fatal.inner.health)

        # they sit alongside the general tiers in one pathogen and resolve by name
        p_tiers = Pathogen(
            name = "Tiers",
            id = 6,
            progressions = [pr_sev, pr_ward, pr_crit, pr_icu, pr_fatal],
            progression_assignment = AgeBasedProgressionAssignment(
                age_groups = ["-59", "60-"],
                progression_categories = ["Severe", "Ward", "Critical", "ICU", "Fatal"],
                stratification_matrix = [[0.2, 0.2, 0.2, 0.2, 0.2], [0.0, 0.0, 0.0, 0.0, 1.0]]),
            transmission_function = ctf
        )
        @test get_progression(p_tiers, Ward) === pr_ward
        @test get_progression(p_tiers, ICU) === pr_icu
        @test get_progression(p_tiers, Fatal) === pr_fatal
        ind_old = Individual(id = Int32(1), sex = Int8(1), age = Int8(70))
        @test GEMS.assign(ind_old, progression_assignment(p_tiers), Xoshiro(1)) == Fatal

        # courses have the shape of the category they copy
        dp_ward = GEMS.calculate_progression(ind_old, Int16(0), pr_ward, Xoshiro(1))
        @test 0 <= dp_ward.severeness_onset <= dp_ward.severeness_offset <= dp_ward.recovery
        @test dp_ward.critical_onset == -1
        for pr in (pr_icu, pr_fatal)
            dp = GEMS.calculate_progression(ind_old, Int16(0), pr, Xoshiro(1))
            @test 0 <= dp.severeness_onset <= dp.critical_onset <= dp.critical_offset <= dp.severeness_offset <= dp.recovery
        end
    end

    @testset "Embedded Health Profile" begin
        # flat health profile parameters embedded directly in a Critical progression
        crit_with_health = Critical(
            exposure_to_infectiousness_onset = poi1,
            infectiousness_onset_to_symptom_onset = poi1,
            symptom_onset_to_severeness_onset = poi1,
            severeness_onset_to_critical_onset = poi2,
            critical_onset_to_critical_offset = poi7,
            critical_offset_to_severeness_offset = poi3,
            severeness_offset_to_recovery = poi4,
            hospital_probability = 0.9,
            hospital_to_icu_probability = 0.5
        )
        @test crit_with_health.health isa CriticalHealthProfile
        @test crit_with_health.health.hospital_probability == 0.9
        @test crit_with_health.health.hospital_to_icu_probability == 0.5

        # health= object and flat kwargs are mutually exclusive
        @test_throws ArgumentError Critical(
            exposure_to_infectiousness_onset = poi1,
            infectiousness_onset_to_symptom_onset = poi1,
            symptom_onset_to_severeness_onset = poi1,
            severeness_onset_to_critical_onset = poi2,
            critical_onset_to_critical_offset = poi7,
            critical_offset_to_severeness_offset = poi3,
            severeness_offset_to_recovery = poi4,
            health = CriticalHealthProfile(),
            hospital_probability = 0.9
        )

        # unknown embedded parameter errors
        @test_throws ArgumentError Critical(
            exposure_to_infectiousness_onset = poi1,
            infectiousness_onset_to_symptom_onset = poi1,
            symptom_onset_to_severeness_onset = poi1,
            severeness_onset_to_critical_onset = poi2,
            critical_onset_to_critical_offset = poi7,
            critical_offset_to_severeness_offset = poi3,
            severeness_offset_to_recovery = poi4,
            bogus_param = 3
        )

        # a Severe tier with no embedded health leaves `.health` as nothing
        @test isnothing(pr_sev.health)
    end

    @testset "Custom Progression Category" begin
        # define custom progression category
        # similar to Mild but with an extra custom parameter
        mutable struct TestProgression <: GEMS.ProgressionCategory
            exposure_to_infectiousness_onset::Distribution
            infectiousness_onset_to_symptom_onset::Distribution
            symptom_onset_to_recovery::Distribution
            custom_parameter::Float64
        end

        # define calcuate progression function
        function GEMS.calculate_progression(individual::Individual, tick::Int16, dp::TestProgression, rng::Xoshiro )
            
            # Calculate the time to infectiousness
            infectiousness_onset = tick + Int16(1) + _rand_val(dp.exposure_to_infectiousness_onset, rng)

            # Calculate the time to symptom onset
            symptom_onset = infectiousness_onset + _rand_val(dp.infectiousness_onset_to_symptom_onset, rng)

            # Calculate the time to recovery
            recovery = symptom_onset + _rand_val(dp.symptom_onset_to_recovery, rng)

            return DiseaseProgression(
                exposure = Int16(tick),
                infectiousness_onset = Int16(infectiousness_onset),
                symptom_onset = Int16(symptom_onset),
                recovery = Int16(recovery)
            )
        end

        # create instance
        tp = TestProgression(
            poi3,
            poi2,
            poi15,
            0.75
        )

        # create pathogen with custom progression
        # no progression assignment needed for this test
        # as it will default to RandomProgressionAssignment with only one option
        p_custom = Pathogen(
            name = "CustomPathogen",
            id = 10,
            progressions = [tp],
            transmission_function = ctf,
        )

        @test length(progressions(p_custom)) == 1
        @test get_progression(p_custom, TestProgression) === tp
        @test tp.custom_parameter == 0.75

        sim = Simulation(pop_size = 1000, pathogen = p_custom, infected_fraction = 0.1)
        run!(sim)
        
        flattened_pc = GEMS.progression_names(pathogens(sim),
            vcat(infectionlogger(sim).pathogen_id...), vcat(infectionlogger(sim).progression_id...))

        # check if all infections used the custom progression category in simulation
        @test all(pc -> pc == :TestProgression, flattened_pc)
        
        # Check if there were infections
        @test length(infectionlogger(sim)) > 0
    end

    @testset "Progression Assignment" begin
        ### RANDOM PROGRESSION ASSIGNMENT
        # THINGS THAT SHOULD WORK
        pgrs = [Asymptomatic, Mild, Severe, Critical]
        rpa = RandomProgressionAssignment(pgrs) 
        i = individuals(sim)[1]

        res = GEMS.assign(i, rpa, rng(sim))
        @test res in pgrs

        # THINGS THAT SHOULD NOT WORK
        # empty progression categories
        @test_throws ArgumentError RandomProgressionAssignment(DataType[])
        # non-existing progression category
        @test_throws ArgumentError RandomProgressionAssignment([Asymptomatic, Mild, Household])
        # duplicate progression category
        @test_throws ArgumentError RandomProgressionAssignment([Asymptomatic, Mild, Mild])
        

        ### AGE-BASED PROGRESSION ASSIGNMENT
        # THINGS THAT SHOULD WORK
        age_groups = ["0-19", "20-39", "40-59", "60-"]
        progression_categories = ["Asymptomatic", "Mild", "Severe", "Critical"]
        stratification_matrix = [
            [1.0, 0.0, 0.0, 0.0],
            [0.0, 1.0, 0.0, 0.0],
            [0.0, 0.0, 1.0, 0.0],
            [0.0, 0.0, 0.0, 1.0]
        ]

        abpa = AgeBasedProgressionAssignment(
            age_groups = age_groups,
            progression_categories = progression_categories,
            stratification_matrix = stratification_matrix
        )

        res = (i -> GEMS.assign(i, abpa, rng(sim))).(individuals(sim))
        for (ind, pc) in zip(individuals(sim), res)
            if age(ind) <= 19
                @test pc == Asymptomatic
            elseif age(ind) <= 39
                @test pc == Mild
            elseif age(ind) <= 59
                @test pc == Severe
            else
                @test pc == Critical
            end
        end

        # THINGS THAT SHOULD NOT WORK
        # -> AGE GROUPS
        # empty age groups
        @test_throws ArgumentError AgeBasedProgressionAssignment(
            age_groups = String[],
            progression_categories = progression_categories,
            stratification_matrix = stratification_matrix
        )
        # non-continuous age groups
        @test_throws ArgumentError AgeBasedProgressionAssignment(
            age_groups = ["0-19", "21-39", "40-59", "60-"],
            progression_categories = progression_categories,
            stratification_matrix = stratification_matrix
        )
        # not starting at 0
        @test_throws ArgumentError AgeBasedProgressionAssignment(
            age_groups = ["10-19", "20-39", "40-59", "60-"],
            progression_categories = progression_categories,
            stratification_matrix = stratification_matrix
        )
        # non-open ended age groups
        @test_throws ArgumentError AgeBasedProgressionAssignment(
            age_groups = ["0-19", "20-39", "40-59", "60-79"],
            progression_categories = progression_categories,
            stratification_matrix = stratification_matrix
        )
        # non-numeric age group
        @test_throws ArgumentError AgeBasedProgressionAssignment(
            age_groups = ["0-19", "20-39", "forty-59", "60-"],
            progression_categories = progression_categories,
            stratification_matrix = stratification_matrix
        )

        # -> PROGRESSION CATEGORIES
        # empty progression categories
        @test_throws ArgumentError AgeBasedProgressionAssignment(
            age_groups = age_groups,
            progression_categories = String[],
            stratification_matrix = stratification_matrix
        )
        # non-existing progression category
        @test_throws ArgumentError AgeBasedProgressionAssignment(
            age_groups = age_groups,
            progression_categories = ["Asymptomatic", "Mild", "Severe", "NonExistingProgression"],
            stratification_matrix = stratification_matrix
        )
        # duplicate progression category
        @test_throws ArgumentError AgeBasedProgressionAssignment(
            age_groups = age_groups,
            progression_categories = ["Asymptomatic", "Mild", "Severe", "Mild"],
            stratification_matrix = stratification_matrix
        )

        # -> STRATIFICATION MATRIX
        # wrong size
        @test_throws ArgumentError AgeBasedProgressionAssignment(
            age_groups = age_groups,
            progression_categories = progression_categories,
            stratification_matrix = [
                [0.5, 0.5, 0.0, 0.0],
                [0.5, 0.5, 0.0, 0.0],
                [0.0, 0.0, 1.0, 0.0]
            ]
        )
        # rows not summing to 1.0
        @test_throws ArgumentError AgeBasedProgressionAssignment(
            age_groups = age_groups,
            progression_categories = progression_categories,
            stratification_matrix = [
                [0.5, 0.5, 0.0, 0.0],
                [0.3, 0.3, 0.0, 0.0],
                [0.0, 0.0, 1.0, 0.0],
                [0.0, 0.0, 0.0, 1.0]
            ]
        )
        # negative values
        @test_throws ArgumentError AgeBasedProgressionAssignment(
            age_groups = age_groups,
            progression_categories = progression_categories,
            stratification_matrix = [
                [0.5, 0.5, 0.0, 0.0],
                [0.5, -0.2, 0.7, 0.0],
                [0.0, 0.0, 1.0, 0.0],
                [0.0, 0.0, 0.0, 1.0]
            ]
        )
        
    end

    @testset "Custom Progression Assignment" begin
        # define custom progression assignment function
        struct EvenOddProgressionAssignment <: GEMS.ProgressionAssignmentFunction
            even_progression::DataType
            odd_progression::DataType
        end

        function GEMS.assign(individual::Individual, pa::EvenOddProgressionAssignment, rng::Xoshiro)
            if iseven(individual.id)
                return pa.even_progression
            else
                return pa.odd_progression
            end
        end

        # create instance
        eo_pa = EvenOddProgressionAssignment(Mild, Asymptomatic)

        # create pathogen with custom progression assignment
        p_eo = Pathogen(
            name = "EvenOddPathogen",
            id = 20,
            progressions = [pr_asymp, pr_mild],
            progression_assignment = eo_pa,
            transmission_function = ctf,
        )

        sim = Simulation(pop_size = 1000, pathogen = p_eo, infected_fraction = 0.1)
        run!(sim)
        
        flat_id_b = vcat(infectionlogger(sim).id_b...)
        flat_pc = GEMS.progression_names(pathogens(sim),
            vcat(infectionlogger(sim).pathogen_id...), vcat(infectionlogger(sim).progression_id...))
        
        # make sure that there were infections
        @test length(flat_id_b) > 0 

        # check if even IDs got Mild and odd IDs got Asymptomatic
        for (ind_id, pc) in zip(flat_id_b, flat_pc)
            if iseven(ind_id)
                @test pc == :Mild
            else
                @test pc == :Asymptomatic
            end
        end

        # assign fallback: unimplemented ProgressionAssignmentFunction throws, through either arity
        struct UnimplementedPA <: GEMS.ProgressionAssignmentFunction end
        @test_throws ErrorException GEMS.assign(individuals(sim)[1], UnimplementedPA(), Xoshiro())
        @test_throws ErrorException GEMS.assign(individuals(sim)[1], UnimplementedPA(),
            ImmunityRegistry(), Int8(1), Xoshiro())

        # a three-argument implementation is reached through the forwarding methods
        @test GEMS.assign(individuals(sim)[2], eo_pa, sim, Int8(1), Int16(0), Xoshiro()) == Mild
        @test GEMS.assign(individuals(sim)[2], eo_pa, ImmunityRegistry(), Int8(1), Xoshiro()) == Mild
        @test GEMS.assign(individuals(sim)[3], eo_pa, ImmunityRegistry(), Int8(1), Xoshiro()) == Asymptomatic
    end

    @testset "Immunity-Aware Progression Assignment" begin
        mkpath_ia(pid, nm) = Pathogen(id = pid, name = nm, progressions = [pr_asymp, pr_mild],
            progression_assignment = ImmunityAwareAssignment(), transmission_function = ctf)

        immunize!(s, ind, pid, acquired) = push_immunity!(GEMS.immunity_registry(s, ind), ind, Int8(pid),
            GEMS.IMMUNITY_SOURCE_NATURAL, Int16(acquired), GEMS.DEFAULT_VACCINE_ID)

        s = Simulation(pop_size = 500, pathogens = (mkpath_ia(1, "IA"),), infected_fraction = 0.0)

        # a naive host: assign sees no immunity
        SEEN_OWN[] = Int8(-1)
        infect!(individuals(s)[1], Int16(10), first_pathogen(s), sim = s, rng = Xoshiro(1))
        @test SEEN_OWN[] == Int8(0)

        # an immune host: assign sees the level held *before* this infection is recorded
        immune = individuals(s)[2]
        immunize!(s, immune, 1, 0)
        pre = immunity_level(immune, s, Int8(1), Int16(10))
        SEEN_OWN[] = Int8(-1)
        infect!(immune, Int16(10), first_pathogen(s), sim = s, rng = Xoshiro(1))
        @test pre == Int8(100)
        @test SEEN_OWN[] == pre

        # immunity to a *different* pathogen is reachable via each_immunity
        s2 = Simulation(pop_size = 500, pathogens = (mkpath_ia(1, "PA"), mkpath_ia(2, "PB")),
            infected_fraction = 0.0)
        host = individuals(s2)[1]
        immunize!(s2, host, 2, 0)
        SEEN_OWN[] = Int8(-1); SEEN_OTHER[] = Int8(-1)
        infect!(host, Int16(10), GEMS.get_pathogen(s2, Int8(1)), sim = s2, rng = Xoshiro(1))
        @test SEEN_OWN[] == Int8(0)
        @test SEEN_OTHER[] == Int8(100)

        # without a Simulation the hook gets `nothing` and reads no immunity rather than erroring
        lone = Individual(id = 1, age = 30, sex = 1)
        SEEN_OWN[] = Int8(-1)
        infect!(lone, Int16(0), mkpath_ia(1, "Lone"), rng = Xoshiro(1))
        @test SEEN_OWN[] == Int8(0)
    end



    @testset "Transmission Function" begin

        @testset "ConstantTransmissionRate" begin
            test_ctr = ConstantTransmissionRate(transmission_rate = 0.3)
            @test test_ctr.transmission_rate == 0.3

            # single-pathogen sim with explicit setup to ensure infecter is infectious
            p_ctr = Pathogen(id=1, name="TestCTR",
                progressions=[Asymptomatic(exposure_to_infectiousness_onset=0, infectiousness_onset_to_recovery=7)],
                transmission_function=test_ctr)
            sim = Simulation(pop_size=1000, pathogens=(p_ctr,), infected_fraction=0.0)
            infecter = individuals(sim)[1]
            suscpt_ind = individuals(sim)[2]
            # infect and advance disease to make infectious
            infect!(infecter, Int16(0), first_pathogen(sim), rng=Xoshiro())
            GEMS.update_individual!(infecter, Int16(1), sim)

            @test transmission_probability(test_ctr, id(first_pathogen(sim)), infecter, suscpt_ind, households(sim)[1], Int16(1), sim) == 0.3
            let inf_l = infectiousness(infecter, sim, id(first_pathogen(sim)))
                imm_l = immunity_level(suscpt_ind, sim, id(first_pathogen(sim)))
                @test effective_transmission_probability(test_ctr, id(first_pathogen(sim)), infecter, suscpt_ind, households(sim)[1], Int16(1), sim) ≈ 0.3 * (inf_l / 100.0) * (1.0 - imm_l / 100.0)
            end

            @test_throws ArgumentError ConstantTransmissionRate(transmission_rate = -0.1)
            @test_throws ArgumentError ConstantTransmissionRate(transmission_rate = 1.5)
            @test_throws ArgumentError ConstantTransmissionRate(transmission_rate = NaN)

            # effective_transmission_probability throws when infecter has zero infectiousness
            @test_throws ArgumentError effective_transmission_probability(test_ctr, id(first_pathogen(sim)), suscpt_ind, individuals(sim)[3], households(sim)[1], Int16(1), sim)
        end

        @testset "AgeDependentTransmissionRate" begin
            age_groups = ["0-19", "20-39", "40-59", "60-"]
            age_transmissions = [0.0, 0.0, 0.0, 0.4]
            abtr = AgeDependentTransmissionRate(
                age_groups = age_groups,
                transmission_rates = age_transmissions
            )

            @test abtr.age_transmission_rates == age_transmissions

            sim = Simulation(pop_size = 1000, transmission_function = abtr)
            run!(sim)
            rd = ResultData(sim)

            # check if all infectees are older than 60
            @test infections(rd) |>
                df -> df[df.tick .>= 1 .&& df.age_b .< 60, :] |> nrow == 0

            # transmission_probability returns only the age-specific base rate
            pid_adtr = id(first_pathogen(sim))
            dummy_adtr = individuals(sim)[1]
            young_adtr = findfirst(i -> age(i) < 20, individuals(sim))
            old_adtr = findfirst(i -> age(i) >= 60, individuals(sim))
            if young_adtr !== nothing
                @test transmission_probability(abtr, pid_adtr, dummy_adtr, individuals(sim)[young_adtr], households(sim)[1], Int16(1), sim) ≈ 0.0
            end
            if old_adtr !== nothing
                @test transmission_probability(abtr, pid_adtr, dummy_adtr, individuals(sim)[old_adtr], households(sim)[1], Int16(1), sim) ≈ 0.4
            end

            @test_throws ArgumentError AgeDependentTransmissionRate(
                age_groups = String[], transmission_rates = Real[])
            @test_throws ArgumentError AgeDependentTransmissionRate(
                age_groups = ["0-19", "21-39", "40-59", "60-"],
                transmission_rates = [0.1, 0.2, 0.3, 0.4])
            @test_throws ArgumentError AgeDependentTransmissionRate(
                age_groups = ["10-19", "20-39", "40-59", "60-"],
                transmission_rates = [0.1, 0.2, 0.3, 0.4])
            @test_throws ArgumentError AgeDependentTransmissionRate(
                age_groups = ["0-19", "20-39", "40-59", "60-79"],
                transmission_rates = [0.1, 0.2, 0.3, 0.4])
            @test_throws ArgumentError AgeDependentTransmissionRate(
                age_groups = ["0-19", "20-39", "forty-59", "60-"],
                transmission_rates = [0.1, 0.2, 0.3, 0.4])
            @test_throws ArgumentError AgeDependentTransmissionRate(
                age_groups = ["0-19", "20-39", "40-59", "60-"],
                transmission_rates = [0.1, 0.2, 0.3])
            @test_throws ArgumentError AgeDependentTransmissionRate(
                age_groups = ["0-19", "20-39", "40-59", "60-"],
                transmission_rates = [0.1, -0.2, 0.3, 0.4])
            @test_throws ArgumentError AgeDependentTransmissionRate(
                age_groups = ["0-19", "20-39", "40-59", "60-"],
                transmission_rates = [0.1, 1.2, 0.3, 0.4])
            @test_throws ArgumentError AgeDependentTransmissionRate(
                age_groups = ["0-19", "20-39", "40-59", "60-"],
                transmission_rates = [0.1, NaN, 0.3, 0.4])

            @test !isempty(@capture_out show(abtr))
        end

        @testset "CrossImmunityTransmissionRate" begin
            pid = Int8(1)
            tf_ci = CrossImmunityTransmissionRate(
                transmission_rate = 0.5,
                cross_immunities = [("PathogenB", 0.6)],
                default_cross_factor = 0.3
            )
            @test tf_ci.transmission_rate == 0.5
            @test tf_ci.modifier.cross_immunities["PathogenB"] == 0.6
            @test !isempty(@capture_out show(tf_ci))

            # constructor validation
            @test_throws ArgumentError CrossImmunityTransmissionRate(transmission_rate = -0.1)
            @test_throws ArgumentError CrossImmunityTransmissionRate(transmission_rate = 1.5)
            @test_throws ArgumentError CrossImmunityTransmissionRate(default_cross_factor = -0.1)
            @test_throws ArgumentError CrossImmunityTransmissionRate(default_cross_factor = 1.5)
            @test_throws ArgumentError CrossImmunityTransmissionRate(default_cross_factor = NaN)
            @test_throws ArgumentError CrossImmunityTransmissionRate(cross_immunities = [("A", NaN)])
            @test_throws ArgumentError CrossImmunityTransmissionRate(
                cross_immunities = [("A", 1.5)])
            @test_throws ArgumentError CrossImmunityTransmissionRate(
                cross_immunities = [("A", 0.5), ("A", 0.3)])   # duplicate name

            p_ci = Pathogen(id=1, name="TestCITR",
                progressions=[Asymptomatic(exposure_to_infectiousness_onset=0, infectiousness_onset_to_recovery=10)],
                transmission_function=tf_ci)
            p_ci2 = Pathogen(id=2, name="PathogenB",
                progressions=[Asymptomatic(exposure_to_infectiousness_onset=0, infectiousness_onset_to_recovery=10)])
            sim_ci = Simulation(pop_size=100, pathogens=(p_ci, p_ci2), infected_fraction=0.0)
            infecter_ci = individuals(sim_ci)[1]
            infectee_ci = individuals(sim_ci)[2]

            infect!(infecter_ci, Int16(0), first_pathogen(sim_ci), rng=Xoshiro())
            GEMS.update_individual!(infecter_ci, Int16(1), sim_ci)
            inf_level = infectiousness(infecter_ci, sim_ci, pid)

            # no other pathogens: base rate = 0.5 (cross product = 1.0; own immunity excluded)
            prob_none = transmission_probability(tf_ci, pid, infecter_ci, infectee_ci,
                households(sim_ci)[1], Int16(1), sim_ci)
            @test prob_none ≈ 0.5
            @test effective_transmission_probability(tf_ci, pid, infecter_ci, infectee_ci,
                households(sim_ci)[1], Int16(1), sim_ci) ≈ 0.5 * (inf_level / 100.0)

            # full self-immunity: effective probability becomes 0
            push_immunity!(immunity_registry(sim_ci, infectee_ci), infectee_ci, pid,
                GEMS.IMMUNITY_SOURCE_NATURAL, Int16(0), Int8(0))
            prob_immune = effective_transmission_probability(tf_ci, pid, infecter_ci, infectee_ci,
                households(sim_ci)[1], Int16(5), sim_ci)
            @test prob_immune ≈ 0.0

            # cross-immunity from a listed pathogen (PathogenB → factor 0.6)
            infectee2_ci = individuals(sim_ci)[3]
            push_immunity!(immunity_registry(sim_ci, infectee2_ci), infectee2_ci, Int8(2),
                GEMS.IMMUNITY_SOURCE_NATURAL, Int16(0), Int8(0))
            prob_listed = effective_transmission_probability(tf_ci, pid, infecter_ci, infectee2_ci,
                households(sim_ci)[1], Int16(1), sim_ci)
            @test prob_listed ≈ 0.5 * (1.0 - 100/100.0 * 0.6) * (inf_level / 100.0)

            # immunity to a pathogen NOT listed in cross_immunities uses default_cross_factor
            tf_ci_def = CrossImmunityTransmissionRate(
                transmission_rate = 0.5, cross_immunities = Tuple{String,Float64}[],
                default_cross_factor = 0.3)
            infectee3_ci = individuals(sim_ci)[4]
            push_immunity!(immunity_registry(sim_ci, infectee3_ci), infectee3_ci, Int8(2),
                GEMS.IMMUNITY_SOURCE_NATURAL, Int16(0), Int8(0))
            prob_default = effective_transmission_probability(tf_ci_def, pid, infecter_ci, infectee3_ci,
                households(sim_ci)[1], Int16(1), sim_ci)
            @test prob_default ≈ 0.5 * (1.0 - 100/100.0 * 0.3) * (inf_level / 100.0)

            # uninfected infecter raises ArgumentError
            @test_throws ArgumentError effective_transmission_probability(tf_ci, pid, infectee_ci,
                individuals(sim_ci)[3], households(sim_ci)[1], Int16(1), sim_ci)
        end

        @testset "ViralInterferenceTransmissionRate" begin
            pid1 = Int8(1)
            pid2 = Int8(2)
            tf_vi = ViralInterferenceTransmissionRate(
                transmission_rate = 0.5,
                interferences = [("PathogenB", 0.4)],
                default_interference_factor = 1.0
            )
            @test tf_vi.transmission_rate == 0.5
            @test tf_vi.modifier.interferences["PathogenB"] == 0.4
            @test !isempty(@capture_out show(tf_vi))

            # constructor validation
            @test_throws ArgumentError ViralInterferenceTransmissionRate(transmission_rate = -0.1)
            @test_throws ArgumentError ViralInterferenceTransmissionRate(transmission_rate = 1.5)
            @test_throws ArgumentError ViralInterferenceTransmissionRate(default_interference_factor = -0.1)
            @test_throws ArgumentError ViralInterferenceTransmissionRate(default_interference_factor = 1.5)
            @test_throws ArgumentError ViralInterferenceTransmissionRate(
                interferences = [("A", 1.5)])
            @test_throws ArgumentError ViralInterferenceTransmissionRate(
                interferences = [("A", 0.5), ("A", 0.3)])   # duplicate name
            @test_throws ArgumentError ViralInterferenceTransmissionRate(default_persistence = -1.0)
            @test_throws ArgumentError ViralInterferenceTransmissionRate(persistence = [("A", -1.0)])
            @test_throws ArgumentError ViralInterferenceTransmissionRate(default_interference_factor = NaN)
            @test_throws ArgumentError ViralInterferenceTransmissionRate(default_persistence = NaN)
            @test_throws ArgumentError ViralInterferenceTransmissionRate(persistence = [("A", NaN)])
            # Inf persistence means interference never wears off
            @test ViralInterferenceTransmissionRate(persistence = [("A", Inf)]).modifier.persistence["A"] == Inf
            @test_throws ArgumentError ViralInterferenceTransmissionRate(
                persistence = [("A", 5.0), ("A", 3.0)])     # duplicate persistence name

            # persistence defaults and TOML [name, ticks] vector parsing
            @test tf_vi.modifier.default_persistence == 0.0
            tf_vi_p = ViralInterferenceTransmissionRate(persistence = [["PathogenB", 14.0]])
            @test tf_vi_p.modifier.persistence["PathogenB"] == 14.0

            p_vi = Pathogen(id=1, name="TestVITR",
                progressions=[Asymptomatic(exposure_to_infectiousness_onset=0, infectiousness_onset_to_recovery=10)],
                transmission_function=tf_vi)
            p_vi2 = Pathogen(id=2, name="PathogenB",
                progressions=[Asymptomatic(exposure_to_infectiousness_onset=0, infectiousness_onset_to_recovery=10)])
            sim_vi = Simulation(pop_size=100, pathogens=(p_vi, p_vi2), infected_fraction=0.0)
            infecter_vi = individuals(sim_vi)[1]
            infectee_vi = individuals(sim_vi)[2]

            infect!(infecter_vi, Int16(0), first_pathogen(sim_vi), rng=Xoshiro())
            GEMS.update_individual!(infecter_vi, Int16(1), sim_vi)
            inf_level = infectiousness(infecter_vi, sim_vi, pid1)

            # no concurrent infections: base rate = 0.5
            @test transmission_probability(tf_vi, pid1, infecter_vi, infectee_vi,
                households(sim_vi)[1], Int16(1), sim_vi) ≈ 0.5
            @test effective_transmission_probability(tf_vi, pid1, infecter_vi, infectee_vi,
                households(sim_vi)[1], Int16(1), sim_vi) ≈ 0.5 * (inf_level / 100.0)

            # concurrent infection with pid2 (PathogenB) reduces susceptibility by factor 0.4
            push_infection!(infection_registry(sim_vi, infectee_vi), infectee_vi, pid2, Int32(99),
                DiseaseProgression(exposure=Int16(0), infectiousness_onset=Int16(1), recovery=Int16(20)))
            @test transmission_probability(tf_vi, pid1, infecter_vi, infectee_vi,
                households(sim_vi)[1], Int16(1), sim_vi) ≈ 0.5 * 0.4
            @test effective_transmission_probability(tf_vi, pid1, infecter_vi, infectee_vi,
                households(sim_vi)[1], Int16(1), sim_vi) ≈ 0.5 * 0.4 * (inf_level / 100.0)

            # TOML-parsed form: [name, factor] vectors are normalized into the Dict
            tf_vi_vv = ViralInterferenceTransmissionRate(
                transmission_rate = 0.5,
                interferences = [["PathogenB", 0.4]])
            @test tf_vi_vv.modifier.interferences["PathogenB"] == 0.4

            # uninfected infecter raises ArgumentError
            @test_throws ArgumentError effective_transmission_probability(tf_vi, pid1, infectee_vi,
                individuals(sim_vi)[3], households(sim_vi)[1], Int16(1), sim_vi)
        end

        @testset "CompositeTransmissionRate" begin
            tf_ctr_c = ConstantTransmissionRate(transmission_rate=0.4)
            tf_int_c = ViralInterferenceModifier(
                interferences=[("PathogenB", 0.5)],
                default_interference_factor=1.0
            )
            combined_tf = CompositeTransmissionRate(tf_ctr_c, tf_int_c)
            @test combined_tf.base === tf_ctr_c
            @test combined_tf.modifiers === (tf_int_c,)

            p_c = Pathogen(id=1, name="TestCombined",
                progressions=[Asymptomatic(exposure_to_infectiousness_onset=0, infectiousness_onset_to_recovery=10)],
                transmission_function=combined_tf)
            p_c2 = Pathogen(id=2, name="PathogenB",
                progressions=[Asymptomatic(exposure_to_infectiousness_onset=0, infectiousness_onset_to_recovery=10)])
            sim_c = Simulation(pop_size=100, pathogens=(p_c, p_c2), infected_fraction=0.0)
            infecter_c = individuals(sim_c)[1]
            infectee_c = individuals(sim_c)[2]
            infect!(infecter_c, Int16(0), first_pathogen(sim_c), rng=Xoshiro())
            GEMS.update_individual!(infecter_c, Int16(1), sim_c)

            pid_c = id(first_pathogen(sim_c))
            inf_level_c = infectiousness(infecter_c, sim_c, pid_c)
            imm_level_c = immunity_level(infectee_c, sim_c, pid_c)

            # no concurrent infections: combined base rate = const_rate * vi_rate
            @test transmission_probability(combined_tf, pid_c, infecter_c, infectee_c, households(sim_c)[1], Int16(1), sim_c) ≈ 0.4 * 1.0
            @test effective_transmission_probability(combined_tf, pid_c, infecter_c, infectee_c, households(sim_c)[1], Int16(1), sim_c) ≈ 0.4 * 1.0 * (inf_level_c / 100.0) * (1.0 - imm_level_c / 100.0)

            # concurrent pid=2 (PathogenB) infection: vi factor becomes 0.5
            push_infection!(infection_registry(sim_c, infectee_c), infectee_c, Int8(2), Int32(99),
                DiseaseProgression(exposure=Int16(0), infectiousness_onset=Int16(1), recovery=Int16(20)))
            @test transmission_probability(combined_tf, pid_c, infecter_c, infectee_c, households(sim_c)[1], Int16(1), sim_c) ≈ 0.4 * 0.5
            @test effective_transmission_probability(combined_tf, pid_c, infecter_c, infectee_c, households(sim_c)[1], Int16(1), sim_c) ≈ 0.4 * 0.5 * (inf_level_c / 100.0) * (1.0 - imm_level_c / 100.0)

            # type stability
            @test @inferred(transmission_probability(combined_tf, pid_c, infecter_c, infectee_c, households(sim_c)[1], Int16(1), sim_c)) isa Float64

            # modifier-as-base is rejected by dispatch
            @test_throws MethodError CompositeTransmissionRate(ViralInterferenceModifier())
        end

        @testset "CrossImmunityModifier" begin
            m_ci = CrossImmunityModifier(
                cross_immunities = [("PathogenB", 0.6)],
                default_cross_factor = 0.3
            )
            @test m_ci.cross_immunities["PathogenB"] == 0.6
            @test m_ci.default_cross_factor == 0.3
            @test !isempty(@capture_out show(m_ci))

            # transmission_factor returns a pure factor, not rate-scaled
            pid = Int8(1)
            p_cim = Pathogen(id=1, name="TestCIM",
                progressions=[Asymptomatic(exposure_to_infectiousness_onset=0, infectiousness_onset_to_recovery=10)],
                transmission_function=CompositeTransmissionRate(ConstantTransmissionRate(transmission_rate=0.5), m_ci))
            sim_cim = Simulation(pop_size=100, pathogens=(p_cim,), infected_fraction=0.0)
            infecter_cim = individuals(sim_cim)[1]
            infectee_cim = individuals(sim_cim)[2]
            infect!(infecter_cim, Int16(0), first_pathogen(sim_cim), rng=Xoshiro())
            GEMS.update_individual!(infecter_cim, Int16(1), sim_cim)

            f_none = transmission_factor(m_ci, pid, infecter_cim, infectee_cim,
                households(sim_cim)[1], Int16(1), sim_cim)
            @test f_none ≈ 1.0
        end

        @testset "ViralInterferenceModifier" begin
            m_vi = ViralInterferenceModifier(
                interferences = [("PathogenB", 0.4)],
                default_interference_factor = 1.0
            )
            @test m_vi.interferences["PathogenB"] == 0.4
            @test !isempty(@capture_out show(m_vi))

            # transmission_factor returns a pure factor, not rate-scaled
            pid1 = Int8(1)
            pid2 = Int8(2)
            p_vim = Pathogen(id=1, name="TestVIM",
                progressions=[Asymptomatic(exposure_to_infectiousness_onset=0, infectiousness_onset_to_recovery=10)],
                transmission_function=CompositeTransmissionRate(ConstantTransmissionRate(transmission_rate=0.5), m_vi))
            p_vim2 = Pathogen(id=2, name="PathogenB",
                progressions=[Asymptomatic(exposure_to_infectiousness_onset=0, infectiousness_onset_to_recovery=10)])
            sim_vim = Simulation(pop_size=100, pathogens=(p_vim, p_vim2), infected_fraction=0.0)
            infecter_vim = individuals(sim_vim)[1]
            infectee_vim = individuals(sim_vim)[2]
            infect!(infecter_vim, Int16(0), first_pathogen(sim_vim), rng=Xoshiro())
            GEMS.update_individual!(infecter_vim, Int16(1), sim_vim)

            f_none = transmission_factor(m_vi, pid1, infecter_vim, infectee_vim,
                households(sim_vim)[1], Int16(1), sim_vim)
            @test f_none ≈ 1.0

            push_infection!(infection_registry(sim_vim, infectee_vim), infectee_vim, pid2, Int32(99),
                DiseaseProgression(exposure=Int16(0), infectiousness_onset=Int16(1), recovery=Int16(20)))
            f_vi = transmission_factor(m_vi, pid1, infecter_vim, infectee_vim,
                households(sim_vim)[1], Int16(1), sim_vim)
            @test f_vi ≈ 0.4

            # --- post-recovery persistence (linear waning) ---
            m_vip = ViralInterferenceModifier(
                interferences = [("PathogenB", 0.4)],
                persistence   = [("PathogenB", 10.0)]
            )
            @test m_vip.persistence["PathogenB"] == 10.0
            @test m_vip.default_persistence == 0.0

            # a recovered (not currently infected) infectee: natural immunity record for
            # PathogenB with natural_acquired_tick == recovery tick 5, no active infection.
            recoveree = individuals(sim_vim)[4]
            push_immunity!(immunity_registry(sim_vim, recoveree), recoveree, pid2,
                GEMS.IMMUNITY_SOURCE_NATURAL, Int16(5), GEMS.DEFAULT_VACCINE_ID)

            # elapsed 0 at recovery tick → full active factor
            @test transmission_factor(m_vip, pid1, infecter_vim, recoveree,
                households(sim_vim)[1], Int16(5), sim_vim) ≈ 0.4
            # midpoint (elapsed 5, window 10) → 0.4 + 0.6*0.5 = 0.7
            @test transmission_factor(m_vip, pid1, infecter_vim, recoveree,
                households(sim_vim)[1], Int16(10), sim_vim) ≈ 0.7
            # window elapsed (elapsed 10 >= 10) → no effect
            @test transmission_factor(m_vip, pid1, infecter_vim, recoveree,
                households(sim_vim)[1], Int16(15), sim_vim) ≈ 1.0
            # before recovery (pending) → no post-recovery interference
            @test transmission_factor(m_vip, pid1, infecter_vim, recoveree,
                households(sim_vim)[1], Int16(4), sim_vim) ≈ 1.0

            # backwards compatible: default_persistence 0 (m_vi) → recovered infectee unaffected
            @test transmission_factor(m_vi, pid1, infecter_vim, recoveree,
                households(sim_vim)[1], Int16(10), sim_vim) ≈ 1.0

            # vaccine-only immunity does not trigger interference
            vaccinee = individuals(sim_vim)[5]
            push_immunity!(immunity_registry(sim_vim, vaccinee), vaccinee, pid2,
                GEMS.IMMUNITY_SOURCE_VACCINE, Int16(5), Int8(1))
            @test transmission_factor(m_vip, pid1, infecter_vim, vaccinee,
                households(sim_vim)[1], Int16(10), sim_vim) ≈ 1.0

            # current pathogen is excluded: recovery from pid1 itself gives no self-interference
            m_self = ViralInterferenceModifier(
                interferences = [("TestVIM", 0.3)],
                persistence   = [("TestVIM", 10.0)]
            )
            selfrec = individuals(sim_vim)[6]
            push_immunity!(immunity_registry(sim_vim, selfrec), selfrec, pid1,
                GEMS.IMMUNITY_SOURCE_NATURAL, Int16(5), GEMS.DEFAULT_VACCINE_ID)
            @test transmission_factor(m_self, pid1, infecter_vim, selfrec,
                households(sim_vim)[1], Int16(6), sim_vim) ≈ 1.0
        end

        @testset "SinusoidalSeasonalModifier" begin
            mod = SinusoidalSeasonalModifier(amplitude=0.5, peak_day=1)
            @test mod.amplitude == 0.5
            @test mod.peak_day == 1
            @test !isempty(@capture_out show(mod))

            # constructor validation
            @test_throws ArgumentError SinusoidalSeasonalModifier(amplitude=-0.1, peak_day=1)
            @test_throws ArgumentError SinusoidalSeasonalModifier(amplitude=1.5, peak_day=1)
            @test_throws ArgumentError SinusoidalSeasonalModifier(amplitude=NaN, peak_day=1)
            @test_throws ArgumentError SinusoidalSeasonalModifier(amplitude=0.5, peak_day=0)
            @test_throws ArgumentError SinusoidalSeasonalModifier(amplitude=0.5, peak_day=366)

            # minimal simulation with controlled start_date (Jan 1 = day 1)
            start = Date(2024, 1, 1)
            p_ssm = Pathogen(id=1, name="TestSSM",
                progressions=[Asymptomatic(exposure_to_infectiousness_onset=0, infectiousness_onset_to_recovery=10)],
                transmission_function=CompositeTransmissionRate(ConstantTransmissionRate(transmission_rate=0.5), mod))
            sim_ssm = Simulation(pop_size=100, pathogens=(p_ssm,), infected_fraction=0.0, start_date=start)
            ind1 = individuals(sim_ssm)[1]
            ind2 = individuals(sim_ssm)[2]
            hh   = households(sim_ssm)[1]
            pid  = Int8(1)

            # tick=0, peak_day=1 → doy=1 → cos(0)=1 → factor = 1.0 + 0.5 = 1.5
            @test transmission_factor(mod, pid, ind1, ind2, hh, Int16(0), sim_ssm) ≈ 1.5

            # tick=182 → Date(2024,1,1)+Day(182) = July 1, doy=183 → near trough
            expected_trough = 1.0 + 0.5 * cos(2π * (183 - 1) / 365.0)
            @test transmission_factor(mod, pid, ind1, ind2, hh, Int16(182), sim_ssm) ≈ expected_trough

            # amplitude=0 → flat factor of 1.0 for any tick
            mod_flat = SinusoidalSeasonalModifier(amplitude=0.0, peak_day=180)
            @test transmission_factor(mod_flat, pid, ind1, ind2, hh, Int16(0),   sim_ssm) ≈ 1.0
            @test transmission_factor(mod_flat, pid, ind1, ind2, hh, Int16(182), sim_ssm) ≈ 1.0

            # SinusoidalSeasonalTransmissionRate struct
            tf_ssm = SinusoidalSeasonalTransmissionRate(transmission_rate=0.4, amplitude=0.5, peak_day=1)
            @test tf_ssm.transmission_rate == 0.4
            @test !isempty(@capture_out show(tf_ssm))

            # constructor validation
            @test_throws ArgumentError SinusoidalSeasonalTransmissionRate(transmission_rate=-0.1, amplitude=0.3, peak_day=1)
            @test_throws ArgumentError SinusoidalSeasonalTransmissionRate(transmission_rate=1.5, amplitude=0.3, peak_day=1)
            @test_throws ArgumentError SinusoidalSeasonalTransmissionRate(transmission_rate=NaN, amplitude=0.3, peak_day=1)

            # transmission_probability = base_rate × seasonal_factor
            @test transmission_probability(tf_ssm, pid, ind1, ind2, hh, Int16(0), sim_ssm) ≈ 0.4 * 1.5
        end

        @testset "SettingModifier" begin
            mod = SettingModifier(factors=Dict("Household" => 3, "SchoolClass" => 1.5), default_factor=0.5)
            @test mod.factors[Household] === 3.0
            @test mod.default_factor === 0.5
            @test !isempty(@capture_out show(mod))
            # entries print sorted, independent of Dict order
            @test sprint(show, mod) == "SettingModifier(Household=3.0, SchoolClass=1.5, default=0.5)"

            # constructor validation
            @test_throws ArgumentError SettingModifier(factors=Dict("NoSuchSetting" => 1.0), default_factor=1.0)
            @test_throws ArgumentError SettingModifier(factors=Dict("Household" => -1.0), default_factor=1.0)
            @test_throws ArgumentError SettingModifier(factors=Dict("Household" => 1.0), default_factor=-0.1)
            @test_throws ArgumentError SettingModifier(factors=Dict("Household" => Inf), default_factor=1.0)
            @test_throws ArgumentError SettingModifier(factors=Dict("Household" => NaN), default_factor=1.0)
            @test_throws ArgumentError SettingModifier(factors=Dict("Household" => 1.0), default_factor=Inf)
            @test_throws ArgumentError SettingModifier(factors=Dict("Household" => 1.0), default_factor=NaN)
            @test_throws UndefKeywordError SettingModifier(factors=Dict("Household" => 1.0))

            p_sm = Pathogen(id=1, name="TestSM",
                progressions=[Asymptomatic(exposure_to_infectiousness_onset=0, infectiousness_onset_to_recovery=10)],
                transmission_function=CompositeTransmissionRate(ConstantTransmissionRate(transmission_rate=0.2), mod))
            sim_sm = Simulation(pop_size=100, pathogens=(p_sm,), infected_fraction=0.0)
            ind1 = individuals(sim_sm)[1]
            ind2 = individuals(sim_sm)[2]
            hh = households(sim_sm)[1]
            office = Office(id=1)
            pid = Int8(1)

            # listed type uses its factor, unlisted type the default
            @test transmission_factor(mod, pid, ind1, ind2, hh, Int16(0), sim_sm) ≈ 3.0
            @test transmission_factor(mod, pid, ind1, ind2, office, Int16(0), sim_sm) ≈ 0.5
            @test transmission_probability(transmission_function(p_sm), pid, ind1, ind2, hh, Int16(0), sim_sm) ≈ 0.2 * 3.0

            # every infectee in a setting gets its factor, so the bound is exact
            @test max_transmission_factor(mod, pid, ind1, hh, Int16(0), sim_sm) ≈ 3.0
            @test max_transmission_factor(mod, pid, ind1, office, Int16(0), sim_sm) ≈ 0.5

            # SettingTransmissionRate struct
            tf_str = SettingTransmissionRate(transmission_rate=0.2, factors=Dict("Household" => 3.0, "Office" => 0.0), default_factor=0.5)
            @test tf_str.transmission_rate == 0.2
            @test !isempty(@capture_out show(tf_str))
            @test_throws ArgumentError SettingTransmissionRate(transmission_rate=1.5, factors=Dict("Household" => 1.0), default_factor=1.0)

            # transmission_probability = base_rate × setting_factor
            @test transmission_probability(tf_str, pid, ind1, ind2, hh, Int16(0), sim_sm) ≈ 0.2 * 3.0
            @test transmission_probability(tf_str, pid, ind1, ind2, office, Int16(0), sim_sm) == 0.0
            @test max_transmission_probability(tf_str, pid, ind1, hh, Int16(0), sim_sm) ≈ 0.2 * 3.0
            @test max_transmission_probability(tf_str, pid, ind1, office, Int16(0), sim_sm) == 0.0
            @test max_transmission_probability(tf_str, pid, ind1, SchoolClass(id=1), Int16(0), sim_sm) ≈ 0.2 * 0.5

            # base rate above 1 is capped before infectiousness and immunity are applied
            tf_cap = SettingTransmissionRate(transmission_rate=0.5, factors=Dict("Household" => 3.0), default_factor=1.0)
            infect!(ind1, Int16(0), first_pathogen(sim_sm), rng=Xoshiro())
            GEMS.update_individual!(ind1, Int16(1), sim_sm)
            inf_sm = infectiousness(ind1, sim_sm, pid)
            imm_sm = immunity_level(ind2, sim_sm, pid)
            @test transmission_probability(tf_cap, pid, ind1, ind2, hh, Int16(1), sim_sm) ≈ 1.5
            @test effective_transmission_probability(tf_cap, pid, ind1, ind2, hh, Int16(1), sim_sm) ≈ 1.0 * (inf_sm / 100.0) * (1.0 - imm_sm / 100.0)
        end

        @testset "Transmission Bounds" begin
            # the infecter sheds pathogen 1; infectees cycle through immune to 1, immune to 2, infected with 2, naive
            function bound_setup(tf; level = 100, profile = FullImmunity())
                pa = Pathogen(id = 1, name = "BoundA",
                    progressions = [Asymptomatic(exposure_to_infectiousness_onset = 0, infectiousness_onset_to_recovery = 10)],
                    transmission_function = tf, infectiousness_profile = ConstantInfectiousness(level = level),
                    immunity_profile = profile)
                pb = Pathogen(id = 2, name = "PathogenB",
                    progressions = [Asymptomatic(exposure_to_infectiousness_onset = 0, infectiousness_onset_to_recovery = 10)])
                s = Simulation(pop_size = 200, pathogens = (pa, pb), infected_fraction = 0.0, start_date = Date(2024, 1, 1))
                infecter = individuals(s)[1]
                infect!(infecter, Int16(0), first_pathogen(s), rng = Xoshiro())
                GEMS.update_individual!(infecter, Int16(1), s)
                infectees = individuals(s)[2:end]
                for (k, ind) in enumerate(infectees)
                    if k % 4 == 1 || k % 4 == 2
                        push_immunity!(immunity_registry(s, ind), ind, Int8(k % 4),
                            GEMS.IMMUNITY_SOURCE_NATURAL, Int16(0), GEMS.DEFAULT_VACCINE_ID)
                    elseif k % 4 == 3
                        push_infection!(infection_registry(s, ind), ind, Int8(2), Int32(k),
                            DiseaseProgression(exposure = Int16(0), infectiousness_onset = Int16(1), recovery = Int16(400)))
                    end
                end
                return s, infecter, infectees
            end

            ages = ["0-19", "20-59", "60-"]
            tfs = (
                ConstantTransmissionRate(transmission_rate = 0.3),
                AgeDependentTransmissionRate(age_groups = ages, transmission_rates = [0.1, 0.5, 0.2]),
                CrossImmunityTransmissionRate(transmission_rate = 0.4, cross_immunities = [("PathogenB", 0.6)], default_cross_factor = 0.3),
                ViralInterferenceTransmissionRate(transmission_rate = 0.4, interferences = [("PathogenB", 0.4)], persistence = [("PathogenB", 10.0)]),
                SinusoidalSeasonalTransmissionRate(transmission_rate = 0.4, amplitude = 0.5, peak_day = 30),
                CompositeTransmissionRate(
                    AgeDependentTransmissionRate(age_groups = ages, transmission_rates = [0.1, 0.5, 0.2]),
                    CrossImmunityModifier(cross_immunities = [("PathogenB", 0.6)]),
                    ViralInterferenceModifier(interferences = [("PathogenB", 0.4)], persistence = [("PathogenB", 10.0)]),
                    SinusoidalSeasonalModifier(amplitude = 0.5, peak_day = 30)),
                SettingTransmissionRate(transmission_rate = 0.2, factors = Dict("Household" => 2.0), default_factor = 1.0))

            # the bound holds for every infectee, tick and infectiousness level
            for tf in tfs, level in (40, 100)
                s, infecter, infectees = bound_setup(tf; level = level)
                hh = households(s)[1]
                @test all(Int16.(0:15:360)) do t
                    b = GEMS.max_effective_transmission_probability(tf, Int8(1), infecter, hh, t, s)
                    all(i -> effective_transmission_probability(tf, Int8(1), infecter, i, hh, t, s) <= b + 1e-12, infectees)
                end
                @test @inferred(GEMS.max_effective_transmission_probability(tf, Int8(1), infecter, hh, Int16(1), s)) isa Float64
            end

            # a naive infectee reaches the bound
            function reaches(tf, t, pick)
                s, infecter, infectees = bound_setup(tf; level = 40)
                naive = infectees[4:4:end][findfirst(pick, infectees[4:4:end])]
                return GEMS.max_effective_transmission_probability(tf, Int8(1), infecter, households(s)[1], t, s) ≈
                    effective_transmission_probability(tf, Int8(1), infecter, naive, households(s)[1], t, s)
            end
            @test reaches(tfs[1], Int16(1), _ -> true)
            @test reaches(tfs[2], Int16(1), i -> 20 <= age(i) <= 59)
            @test all(t -> reaches(tfs[5], t, _ -> true), Int16.(0:60:360))
            @test reaches(tfs[7], Int16(1), _ -> true)

            # custom functions and modifiers fall back to no thinning
            struct UnboundedTF <: GEMS.TransmissionFunction end
            GEMS.transmission_probability(::UnboundedTF, pathogen_id::Int8, infecter::Individual, infectee::Individual,
                setting::Setting, tick::Int16, sim::GEMS.Simulation, rng::Xoshiro) = 0.5
            struct DoublingModifier <: GEMS.TransmissionModifier end
            GEMS.transmission_factor(::DoublingModifier, pathogen_id::Int8, infecter::Individual, infectee::Individual,
                setting::Setting, tick::Int16, sim::GEMS.Simulation, rng::Xoshiro) = 2.0

            s, infecter, _ = bound_setup(UnboundedTF(); level = 40)
            hh = households(s)[1]
            @test max_transmission_probability(UnboundedTF(), Int8(1), infecter, hh, Int16(1), s) == 1.0
            @test GEMS.max_effective_transmission_probability(UnboundedTF(), Int8(1), infecter, hh, Int16(1), s) ≈ 0.4
            doubled = CompositeTransmissionRate(ConstantTransmissionRate(transmission_rate = 0.4), DoublingModifier())
            @test max_transmission_probability(doubled, Int8(1), infecter, hh, Int16(1), s) == Inf
            s, infecter, _ = bound_setup(doubled)
            @test GEMS.max_effective_transmission_probability(doubled, Int8(1), infecter, households(s)[1], Int16(1), s) == 1.0
            # a zero rate stays zero under an unbounded modifier
            silenced = CompositeTransmissionRate(ConstantTransmissionRate(transmission_rate = 0.0), DoublingModifier())
            @test max_transmission_probability(silenced, Int8(1), infecter, households(s)[1], Int16(1), s) == 0.0

            # a built-in's type-level bound equals its bound in every setting of that type
            for tf in tfs
                s, infecter, _ = bound_setup(tf; level = 40)
                @test all(GEMS.settingtypes(GEMS.settingscontainer(s))) do T
                    stngs = GEMS.settings(s, T)
                    isempty(stngs) || all(Int16.(0:60:360)) do t
                        GEMS.max_effective_transmission_probability_in_type(tf, Int8(1), infecter, T, t, s) ==
                            GEMS.max_effective_transmission_probability(tf, Int8(1), infecter, first(stngs), t, s)
                    end
                end
                @test @inferred(GEMS.max_effective_transmission_probability_in_type(tf, Int8(1), infecter, Household, Int16(1), s)) isa Float64
            end
            # without one, the effective type-level bound is 1, which no probability exceeds
            s, infecter, _ = bound_setup(UnboundedTF(); level = 40)
            @test GEMS.max_transmission_probability_in_type(UnboundedTF(), Int8(1), infecter, Household, Int16(1), s) == Inf
            @test GEMS.max_effective_transmission_probability_in_type(UnboundedTF(), Int8(1), infecter, Household, Int16(1), s) == 1.0
            @test GEMS.max_transmission_probability_in_type(doubled, Int8(1), infecter, Household, Int16(1), s) == Inf
            @test GEMS.max_transmission_probability_in_type(silenced, Int8(1), infecter, Household, Int16(1), s) == 0.0

            # pathogens whose bounds pre-thinning may rely on
            struct OwnEffectiveTF <: GEMS.TransmissionFunction end
            GEMS.effective_transmission_probability(::OwnEffectiveTF, pathogen_id::Int8, infecter::Individual, infectee::Individual,
                setting::Household, tick::Int16, sim::GEMS.Simulation, rng::Xoshiro) = 1.0
            struct BoundedDoubleImmunity <: GEMS.ImmunityProfile end
            GEMS.calculate_immunity(::BoundedDoubleImmunity, s::ImmunityState, i::Individual, t::Int16, r::Xoshiro) =
                GEMS.immunity_active(s, t) ? Int8(100) : Int8(0)
            GEMS.susceptibility_factor(::BoundedDoubleImmunity, level::Int8) = 2.0 - level / 100.0
            GEMS.susceptibility_bound(::BoundedDoubleImmunity) = 2.0

            prethinnable(tf, profile = FullImmunity()) =
                GEMS._prethinnable(Pathogen(id = 1, name = "P", transmission_function = tf, immunity_profile = profile))
            @test prethinnable(ConstantTransmissionRate())
            @test prethinnable(UnboundedTF())
            @test prethinnable(doubled)
            @test all(prethinnable, tfs)
            # an override for a narrower setting type counts
            @test !prethinnable(OwnEffectiveTF())
            @test !prethinnable(ConstantTransmissionRate(), HalfImmunity())
            @test !prethinnable(ConstantTransmissionRate(), SeverityOnlyImmunity())
            @test prethinnable(ConstantTransmissionRate(), BoundedDoubleImmunity())

            s, infecter, _ = bound_setup(tfs[1]; level = 40, profile = BoundedDoubleImmunity())
            @test GEMS.max_effective_transmission_probability(tfs[1], Int8(1), infecter, households(s)[1], Int16(1), s) ≈ 0.3 * 0.4 * 2.0
        end

    end

    @testset "Custom Transmission Function" begin

        # define transmission function to only infect kids under 15 years old
        struct KidsOnlyTransmission <: GEMS.TransmissionFunction
            base_rate::Float64
        end

        function GEMS.transmission_probability(
                transFunc::KidsOnlyTransmission,
                pathogen_id::Int8,
                infecter::Individual,
                infectee::Individual,
                setting::Setting,
                tick::Int16,
                sim::GEMS.Simulation,
                rng::Xoshiro
            )::Float64

            if age(infecter) < 15 && age(infectee) < 15
                return transFunc.base_rate
            else
                return 0.0
            end
        end

        # create instance
        kotf = KidsOnlyTransmission(0.5)
        
        sim = Simulation(pop_size = 10_000, transmission_function = kotf)
        run!(sim)
        rd = ResultData(sim)

        # check if all infections are between kids under 15
        @test infections(rd) |>
            df -> df[df.tick .>= 1 .&& (df.age_a .>= 15 .|| df.age_b .>= 15), :] |> nrow == 0

        @testset "Abstract TransmissionFunction fallbacks" begin
            sim_k = Simulation(pop_size=100, transmission_function=KidsOnlyTransmission(0.5),
                               infected_fraction=0.0)
            infecter_k = individuals(sim_k)[1]
            infectee_k = individuals(sim_k)[2]
            infect!(infecter_k, Int16(0), first_pathogen(sim_k), rng=Xoshiro())
            GEMS.update_individual!(infecter_k, Int16(1), sim_k)

            # no-rng wrapper: KidsOnlyTransmission only defines the rng overload, so calling
            # without rng goes through the abstract convenience wrapper in pathogen_components.jl
            @test transmission_probability(KidsOnlyTransmission(0.5), Int8(1), infecter_k,
                infectee_k, households(sim_k)[1], Int16(1), sim_k) isa Float64

            # fallback for a type with no implementation throws
            struct UnimplementedTF <: GEMS.TransmissionFunction end
            @test_throws ErrorException transmission_probability(UnimplementedTF(), Int8(1),
                infecter_k, infectee_k, households(sim_k)[1], Int16(1), sim_k, Xoshiro())
        end

    end

    ###
    ### ImmunityProfile
    ###
    @testset "ImmunityProfile" begin

        ind = Individual(id=1, sex=0, age=30)
        rng = Xoshiro()
        pid = Int8(1)

        # helper: build an ImmunityState from tick values
        nat_state(t) = ImmunityState(Int32(0), Int16(t), GEMS.NO_IMMUNITY_TICK, pid, GEMS.DEFAULT_VACCINE_ID, Int8(0))
        vac_state(t) = ImmunityState(Int32(0), GEMS.NO_IMMUNITY_TICK, Int16(t), pid, Int8(1), Int8(1))
        both_state(nt, vt) = ImmunityState(Int32(0), Int16(nt), Int16(vt), pid, Int8(1), Int8(1))
        empty_state = ImmunityState()

        @testset "FullImmunity" begin
            p = FullImmunity()

            # no acquisition: level 0
            @test calculate_immunity(p, empty_state, ind, Int16(10), rng) == Int8(0)

            # natural acquired in the past: level 100
            @test calculate_immunity(p, nat_state(5), ind, Int16(5), rng) == Int8(100)
            @test calculate_immunity(p, nat_state(5), ind, Int16(10), rng) == Int8(100)

            # vaccine acquired: level 100
            @test calculate_immunity(p, vac_state(3), ind, Int16(3), rng) == Int8(100)

            # not yet acquired (future tick): level 0
            @test calculate_immunity(p, nat_state(10), ind, Int16(5), rng) == Int8(0)
        end

        @testset "NoImmunity" begin
            p = NoImmunity()

            # always returns 0 regardless of acquisition
            @test calculate_immunity(p, empty_state, ind, Int16(10), rng) == Int8(0)
            @test calculate_immunity(p, nat_state(5), ind, Int16(10), rng) == Int8(0)
            @test calculate_immunity(p, vac_state(3), ind, Int16(10), rng) == Int8(0)
        end

        @testset "ExponentialWaning" begin
            # validation
            @test_throws ArgumentError ExponentialWaning(halflife=-1.0)
            @test_throws ArgumentError ExponentialWaning(floor=Int8(-1))
            @test_throws ArgumentError ExponentialWaning(floor=Int8(101))
            @test_throws ArgumentError ExponentialWaning(vaccine_buildup_duration=Int16(-1))
            @test_throws ArgumentError ExponentialWaning(natural_peak=101)

            p = ExponentialWaning(halflife=180.0)

            # at acquisition tick: full immunity
            @test calculate_immunity(p, nat_state(0), ind, Int16(0), rng) == Int8(100)

            # after one halflife: ~50
            @test calculate_immunity(p, nat_state(0), ind, Int16(180), rng) == Int8(50)

            # floor clamping
            p_floor = ExponentialWaning(halflife=1.0, floor=Int8(30))
            @test calculate_immunity(p_floor, nat_state(0), ind, Int16(1000), rng) >= Int8(30)

            # vaccine buildup: during buildup window immunity rises, not yet at peak
            p_buildup = ExponentialWaning(halflife=180.0, vaccine_buildup_duration=Int16(10))
            mid_buildup = calculate_immunity(p_buildup, vac_state(0), ind, Int16(5), rng)
            @test 0 < mid_buildup < 100

            # combined natural + vaccine: higher than either alone (independent barriers)
            nat_only = calculate_immunity(p, nat_state(0), ind, Int16(180), rng)
            both = calculate_immunity(p, both_state(0, 0), ind, Int16(180), rng)
            @test both > nat_only
        end

        @testset "SigmoidalWaning" begin
            # validation
            @test_throws ArgumentError SigmoidalWaning(halflife=-1.0)
            @test_throws ArgumentError SigmoidalWaning(hill=-1.0)
            @test_throws ArgumentError SigmoidalWaning(floor=Int8(-1))
            @test_throws ArgumentError SigmoidalWaning(vaccine_buildup_duration=Int16(-1))
            @test_throws ArgumentError SigmoidalWaning(natural_peak=-1)

            p = SigmoidalWaning(halflife=180.0, hill=3.0)

            # at acquisition: full immunity
            @test calculate_immunity(p, nat_state(0), ind, Int16(0), rng) == Int8(100)

            # at halflife: ~50
            @test calculate_immunity(p, nat_state(0), ind, Int16(180), rng) == Int8(50)

            # floor clamping
            p_floor = SigmoidalWaning(halflife=1.0, floor=Int8(20))
            @test calculate_immunity(p_floor, nat_state(0), ind, Int16(10000), rng) >= Int8(20)

            # combined sources: higher than single source
            single = calculate_immunity(p, nat_state(0), ind, Int16(180), rng)
            combined = calculate_immunity(p, both_state(0, 0), ind, Int16(180), rng)
            @test combined > single

            # vaccine buildup ramp for SigmoidalWaning
            p_sig_buildup = SigmoidalWaning(halflife=180.0, vaccine_buildup_duration=Int16(10))
            mid_buildup_sig = calculate_immunity(p_sig_buildup, vac_state(0), ind, Int16(5), rng)
            @test 0 < mid_buildup_sig < 100
        end

        @testset "Booster buildup" begin
            dose(t, interval) = ImmunityState(0, GEMS.NO_IMMUNITY_TICK, t, pid, 1, 2, GEMS._encode_dose_interval(interval))
            # intervals of 180 and 7 ticks decode exactly
            booster = dose(180, 180)
            no_prev = ImmunityState(0, GEMS.NO_IMMUNITY_TICK, 180, pid, 1, 2)
            overlap = dose(7, 7)

            for p in (ExponentialWaning(halflife = 180.0, vaccine_buildup_duration = Int16(14)),
                      SigmoidalWaning(halflife = 180.0, vaccine_buildup_duration = Int16(14)))
                level(s, t) = calculate_immunity(p, s, ind, Int16(t), rng)
                # during its buildup the booster is the higher of its ramp and what the first dose still gives
                @test all(t -> level(booster, t) == max(level(vac_state(180), t), level(vac_state(0), t)), 180:193)
                @test level(no_prev, 181) < level(booster, 181)
                # it ends at the peak, and after its buildup it is a single dose (no accumulation)
                @test level(booster, 194) == Int8(100)
                @test all(t -> level(booster, t) == level(vac_state(180), t), 194:400)
                # a first dose still ramps from 0
                @test level(vac_state(0), 0) == Int8(0)
                # a dose during the previous dose's buildup: the previous one keeps ramping
                @test all(t -> level(overlap, t) == max(level(vac_state(7), t), level(vac_state(0), t)), 7:20)
            end

            # without a buildup the interval changes nothing
            p0 = ExponentialWaning(halflife = 180.0)
            @test all(t -> calculate_immunity(p0, booster, ind, Int16(t), rng) == calculate_immunity(p0, no_prev, ind, Int16(t), rng), 160:260)
        end

        @testset "Vaccine peaks" begin
            vp(peak, buildup = -1) = GEMS.VaccineProtection(peak, peak, buildup)
            no_prev = GEMS.VaccineProtection()
            # built-ins implement the 7-arg method; a profile with only the deprecated 5-arg one warns at its pathogen
            @test all(p -> GEMS._has_own_method(calculate_immunity, p), (FullImmunity(), NoImmunity(), ExponentialWaning(), SigmoidalWaning()))
            @test !GEMS._has_own_method(calculate_immunity, SeverityOnlyImmunity())
            @test_logs (:warn, r"deprecated 5-arg") match_mode=:any Pathogen(id = 1, name = "Old", immunity_profile = SeverityOnlyImmunity())
            # the profile's vaccine buildup is deprecated in favour of the vaccine's
            @test_deprecated ExponentialWaning(vaccine_buildup_duration = Int16(5))
            @test_deprecated SigmoidalWaning(vaccine_buildup_duration = Int16(5))

            # a custom WaningImmunity only defines its shape and gets peaks, buildup and combination
            @test FullImmunity() isa WaningImmunity && !(NoImmunity() isa WaningImmunity)
            lw = LinearWaning()
            @test GEMS._has_own_method(calculate_immunity, lw)
            @test calculate_immunity(lw, nat_state(0), ind, Int16(30), rng) == Int8(70)
            @test calculate_immunity(lw, vac_state(0), vp(60, 10), no_prev, ind, Int16(5), rng) == Int8(30)
            @test calculate_immunity(lw, vac_state(0), vp(60, 10), no_prev, ind, Int16(30), rng) == Int8(40)
            @test calculate_immunity(lw, both_state(0, 0), vp(60, 0), no_prev, ind, Int16(30), rng) == Int8(79)
            @test_throws ErrorException calculate_immunity(ShapelessWaning(), nat_state(0), ind, Int16(1), rng)
            # config tables find profiles below WaningImmunity
            @test GEMS.create_immunity_profile(Dict("type" => "FullImmunity")) isa FullImmunity
            @test GEMS.create_immunity_profile(Dict("type" => "LinearWaning")) isa LinearWaning

            # the 5-arg methods are the 7-arg ones with the default entries
            for p in (FullImmunity(), ExponentialWaning(vaccine_buildup_duration = Int16(10)), SigmoidalWaning(vaccine_buildup_duration = Int16(10)))
                @test all(t -> calculate_immunity(p, both_state(0, 3), ind, Int16(t), rng) ==
                    calculate_immunity(p, both_state(0, 3), no_prev, no_prev, ind, Int16(t), rng), 0:300)
            end
            # FullImmunity: a dose ramps to the vaccine's peak over its buildup and stays there; natural stays full
            @test calculate_immunity(FullImmunity(), vac_state(0), vp(60, 10), no_prev, ind, Int16(5), rng) == Int8(30)
            @test calculate_immunity(FullImmunity(), vac_state(0), vp(60, 10), no_prev, ind, Int16(1000), rng) == Int8(60)
            @test calculate_immunity(FullImmunity(), both_state(0, 0), vp(60), no_prev, ind, Int16(1000), rng) == Int8(100)
            # waning profiles cap the floor at the vaccine's peak
            @test calculate_immunity(ExponentialWaning(halflife = 1.0, floor = Int8(30)), vac_state(0), vp(20), no_prev, ind, Int16(500), rng) == Int8(20)
            # a profile without the 7-arg method ignores the entries
            @test calculate_immunity(SeverityOnlyImmunity(), vac_state(0), vp(20), no_prev, ind, Int16(5), rng) ==
                calculate_immunity(SeverityOnlyImmunity(), vac_state(0), ind, Int16(5), rng)

            # old positional constructors, and natural_peak from a config table
            @test ExponentialWaning(180.0, 0, 0) == ExponentialWaning()
            @test SigmoidalWaning(180.0, 3.0, 0, 0) == SigmoidalWaning()
            @test GEMS.create_immunity_profile(Dict("type" => "ExponentialWaning", "parameters" => Dict("natural_peak" => 70))).natural_peak == Int8(70)
        end

        @testset "Severity" begin
            vp(peak, severity_peak = peak, buildup = -1) = GEMS.VaccineProtection(peak, severity_peak, buildup)
            inf(p, s, v, t, pv = v) = calculate_immunity(p, s, v, pv, ind, Int16(t), rng)
            sev(p, s, v, t, pv = v) = calculate_severity_immunity(p, s, v, pv, ind, Int16(t), rng)

            # only the peaks are ordered; the message names both fields
            err = try
                ExponentialWaning(natural_peak = 80, severity_natural_peak = 70)
            catch e
                e
            end
            @test err isa ArgumentError && occursin("severity_natural_peak", err.msg)
            @test_throws ArgumentError SigmoidalWaning(severity_natural_peak = 101)
            @test_throws ArgumentError ExponentialWaning(severity_halflife = 0.0)
            @test_throws ArgumentError SigmoidalWaning(severity_floor = Int8(-1))
            @test ExponentialWaning(halflife = 90.0, severity_halflife = 10.0) isa ExponentialWaning

            # by default the severity curve is the infection curve, so there is no severity protection
            @test ExponentialWaning(halflife = 50.0, floor = Int8(5)).severity_halflife == 50.0f0
            for p in (FullImmunity(), ExponentialWaning(halflife = 90.0), SigmoidalWaning(halflife = 90.0), LinearWaning())
                @test all(((s, t),) -> sev(p, s, vp(60), t) == inf(p, s, vp(60), t),
                    Iterators.product((nat_state(0), vac_state(0), both_state(0, 30)), 0:20:300))
            end

            # its own peak, halflife and floor, and the vaccine's severity_peak
            p = ExponentialWaning(halflife = 90.0, natural_peak = 80, severity_natural_peak = 100,
                severity_halflife = 360.0, severity_floor = Int8(20))
            @test inf(p, nat_state(0), vp(60), 90) == Int8(40)
            @test sev(p, nat_state(0), vp(60), 360) == Int8(50)
            @test sev(p, nat_state(0), vp(60), 10000) == Int8(20)
            @test sev(p, vac_state(0), vp(50, 90), 0) == Int8(90)
            @test sev(p, vac_state(0), vp(50, 90), 360) == Int8(45)
            # hybrid immunity on both endpoints
            @test inf(p, both_state(0, 0), vp(50, 90), 180) == Int8(30)
            @test sev(p, both_state(0, 0), vp(50, 90), 180) == Int8(90)
            # a booster keeps the severity curve up during its buildup
            booster = ImmunityState(0, GEMS.NO_IMMUNITY_TICK, 120, pid, 1, 2, GEMS._encode_dose_interval(120))
            @test all(t -> sev(p, booster, vp(50, 90, 14), t) >= sev(p, vac_state(0), vp(50, 90, 14), t) - 2, 120:133)

            # profiles without severity protection of their own return nothing; WaningImmunity subtypes have it
            @test isnothing(sev(SeverityOnlyImmunity(), nat_state(0), vp(60), 1))
            @test isnothing(sev(NoImmunity(), nat_state(0), vp(60), 1))
            @test sev(LinearWaning(), nat_state(0), vp(60), 30) == Int8(70)

            # old positional constructors keep the default severity curve; severity keys from a config table
            old = ExponentialWaning(90.0, 10, 0)
            @test (old.natural_peak, old.severity_natural_peak, old.severity_halflife, old.severity_floor) == (100, 100, 90.0f0, 10)
            q = GEMS.create_immunity_profile(Dict("type" => "SigmoidalWaning",
                "parameters" => Dict("severity_halflife" => 365, "severity_floor" => 20)))
            @test q.severity_halflife == 365.0f0 && q.severity_floor == Int8(20) && q.halflife == 180.0f0

            # the downgrade probability given infection: severe cases prevented beyond infection protection
            dp(p, i, s) = GEMS._severity_downgrade_probability(p, Int8(i), Int8(s))
            @test dp(FullImmunity(), 50, 90) ≈ 0.8
            @test dp(FullImmunity(), 50, 50) == 0.0
            @test dp(FullImmunity(), 60, 40) == 0.0
            @test dp(FullImmunity(), 100, 100) == 0.0
            @test all(((i, s),) -> 0.0 <= dp(FullImmunity(), i, s) <= 1.0, Iterators.product(0:5:100, 0:5:100))
            # with the profile's own susceptibility_factor: HalfImmunity at level 100 halves infections
            @test dp(HalfImmunity(), 100, 75) ≈ 0.5

            # severity tiers of the built-in categories; undeclared categories have none
            @test GEMS.severity_tier.((Asymptomatic, Mild, Symptomatic)) == (:asymptomatic, :mild, :mild)
            @test all(==(:severe), GEMS.severity_tier.((Severe, Ward, Hospitalized)))
            @test all(==(:critical), GEMS.severity_tier.((Critical, ICU, Fatal, LegacyCritical)))
            struct UntieredCategory <: ProgressionCategory end
            struct MistieredCategory <: ProgressionCategory end
            GEMS.severity_tier(::Type{MistieredCategory}) = :Severe
            @test isnothing(GEMS.severity_tier(UntieredCategory))
            @test_throws ArgumentError Pathogen(name = "mistiered", progressions = [MistieredCategory()])

            # a protected :severe category becomes the first :mild one, else the first :asymptomatic one
            mild = Mild(exposure_to_infectiousness_onset = 1, infectiousness_onset_to_symptom_onset = 1, symptom_onset_to_recovery = 5)
            asymp = Asymptomatic(exposure_to_infectiousness_onset = 1, infectiousness_onset_to_recovery = 5)
            severe = Severe(exposure_to_infectiousness_onset = 1, infectiousness_onset_to_symptom_onset = 1,
                symptom_onset_to_severeness_onset = 1, severeness_onset_to_severeness_offset = 3, severeness_offset_to_recovery = 2)
            critical = Critical(exposure_to_infectiousness_onset = 1, infectiousness_onset_to_symptom_onset = 1,
                symptom_onset_to_severeness_onset = 1, severeness_onset_to_critical_onset = 1, critical_onset_to_critical_offset = 3,
                critical_offset_to_severeness_offset = 2, severeness_offset_to_recovery = 3)
            @test GEMS._severe_category((mild, severe), Severe) && GEMS._severe_category((mild, critical), Critical)
            @test !GEMS._severe_category((mild, severe), Mild) && !GEMS._severe_category((asymp, severe), Asymptomatic)
            @test !GEMS._severe_category((mild,), Severe)
            @test GEMS._downgrade_target((asymp, mild, severe)) === Mild
            @test GEMS._downgrade_target((asymp, severe)) === Asymptomatic
            @test isnothing(GEMS._downgrade_target((severe, UntieredCategory())))
        end

        @testset "Abstract ImmunityProfile fallbacks" begin
            struct UnimplementedImmunityProfile <: GEMS.ImmunityProfile end
            p = UnimplementedImmunityProfile()
            state = ImmunityState(Int32(0), Int16(0), GEMS.NO_IMMUNITY_TICK, Int8(1),
                                  GEMS.DEFAULT_VACCINE_ID, Int8(0))

            # calculate_immunity with rng throws
            @test_throws ErrorException calculate_immunity(p, state, ind, Int16(1), rng)
            # calculate_immunity without rng delegates through the wrapper, also throws
            @test_throws ErrorException calculate_immunity(p, state, ind, Int16(1))
        end

        @testset "Susceptibility Factor" begin
            # default is a proportional reduction, for every built-in profile
            for prof in (FullImmunity(), NoImmunity(), ExponentialWaning(), SigmoidalWaning())
                @test all(l -> susceptibility_factor(prof, Int8(l)) ≈ 1.0 - l / 100.0, 0:10:100)
            end

            # a profile can decouple immunity from transmission, or scale it partially
            @test susceptibility_factor(SeverityOnlyImmunity(), Int8(100)) == 1.0
            @test susceptibility_factor(HalfImmunity(), Int8(100)) == 0.5
            @test susceptibility_factor(HalfImmunity(), Int8(50)) == 0.75

            # end to end: the level stays readable while its effect on transmission changes
            function etp_with(profile)
                tf = ConstantTransmissionRate(transmission_rate = 0.3)
                pr_asymp_det = Asymptomatic(
                    exposure_to_infectiousness_onset = 0,
                    infectiousness_onset_to_recovery = 5
                )
                p = Pathogen(id = 1, name = "SF", progressions = [pr_asymp_det],
                    progression_assignment = RandomProgressionAssignment([Asymptomatic]),
                    transmission_function = tf, immunity_profile = profile)
                s = Simulation(pop_size = 500, pathogens = (p,), infected_fraction = 0.0)
                infctr, trgt = individuals(s)[1], individuals(s)[2]
                infect!(infctr, Int16(0), first_pathogen(s), sim = s, rng = Xoshiro(1))
                GEMS.flush_pending_infections!(s)
                GEMS.update_individual!(infctr, Int16(1), s)
                push_immunity!(GEMS.immunity_registry(s, trgt), trgt, Int8(1),
                    GEMS.IMMUNITY_SOURCE_NATURAL, Int16(0), GEMS.DEFAULT_VACCINE_ID)
                lvl = immunity_level(trgt, s, Int8(1), Int16(1))
                inf = infectiousness(infctr, s, Int8(1))
                p_eff = effective_transmission_probability(tf, Int8(1), infctr, trgt,
                    households(s)[1], Int16(1), s, Xoshiro())
                return lvl, p_eff, 0.3 * inf / 100.0
            end

            lvl, p_eff, base = etp_with(FullImmunity())
            @test lvl == Int8(100) && p_eff ≈ 0.0

            # nonzero immunity, no effect on transmission
            lvl, p_eff, base = etp_with(SeverityOnlyImmunity())
            @test lvl == Int8(100) && p_eff ≈ base

            lvl, p_eff, base = etp_with(HalfImmunity())
            @test lvl == Int8(100) && p_eff ≈ 0.5 * base
        end

    end


    ###
    ### InfectiousnessProfile
    ###
    @testset "InfectiousnessProfile" begin

        ind = Individual(id=1, sex=0, age=30)
        rng = Xoshiro()

        # helper: InfectionState from a DiseaseProgression
        mk_state(dp) = InfectionState(Int8(1), Int32(1), dp)

        @testset "ConstantInfectiousness" begin
            p = ConstantInfectiousness()
            @test p.level == Int8(100)

            p50 = ConstantInfectiousness(level=50)
            @test p50.level == Int8(50)

            state = mk_state(DiseaseProgression(
                exposure=Int16(1), infectiousness_onset=Int16(3), recovery=Int16(20)))

            # before onset: 0
            @test calculate_infectiousness(p, state, ind, Int16(2), rng) == Int8(0)

            # inside window: returns level
            @test calculate_infectiousness(p, state, ind, Int16(5), rng) == Int8(100)
            @test calculate_infectiousness(p50, state, ind, Int16(5), rng) == Int8(50)

            # at or after recovery: 0
            @test calculate_infectiousness(p, state, ind, Int16(20), rng) == Int8(0)
        end

        @testset "StagedInfectiousness" begin
            # validation: negative values rejected
            @test_throws ArgumentError StagedInfectiousness(asymptomatic=-1)

            p = StagedInfectiousness(asymptomatic=Int8(10), presymptomatic=Int8(30),
                                     symptomatic=Int8(70), severe=Int8(90), critical=Int8(100))

            # outside window: 0
            state_out = mk_state(DiseaseProgression(
                exposure=Int16(1), infectiousness_onset=Int16(3), recovery=Int16(20)))
            @test calculate_infectiousness(p, state_out, ind, Int16(2), rng) == Int8(0)
            @test calculate_infectiousness(p, state_out, ind, Int16(20), rng) == Int8(0)

            # asymptomatic: symptom_onset stays DEFAULT_TICK
            state_asymp = mk_state(DiseaseProgression(
                exposure=Int16(1), infectiousness_onset=Int16(3), recovery=Int16(20)))
            @test calculate_infectiousness(p, state_asymp, ind, Int16(5), rng) == Int8(10)

            # presymptomatic: past onset, before symptom_onset
            state_pre = mk_state(DiseaseProgression(
                exposure=Int16(1), infectiousness_onset=Int16(3),
                symptom_onset=Int16(10), recovery=Int16(20)))
            @test calculate_infectiousness(p, state_pre, ind, Int16(5), rng) == Int8(30)

            # symptomatic: past symptom_onset, not severe
            @test calculate_infectiousness(p, state_pre, ind, Int16(12), rng) == Int8(70)

            # severe: past severeness_onset, before offset
            state_sev = mk_state(DiseaseProgression(
                exposure=Int16(1), infectiousness_onset=Int16(3), symptom_onset=Int16(5),
                severeness_onset=Int16(8), severeness_offset=Int16(20), recovery=Int16(25)))
            @test calculate_infectiousness(p, state_sev, ind, Int16(10), rng) == Int8(90)

            # critical: in critical window
            state_crit = mk_state(DiseaseProgression(
                exposure=Int16(1), infectiousness_onset=Int16(3), symptom_onset=Int16(5),
                severeness_onset=Int16(8), severeness_offset=Int16(25),
                critical_onset=Int16(10), critical_offset=Int16(20), recovery=Int16(30)))
            @test calculate_infectiousness(p, state_crit, ind, Int16(12), rng) == Int8(100)
        end

        @testset "Abstract InfectiousnessProfile fallback" begin
            struct UnimplementedInfectiousnessProfile <: GEMS.InfectiousnessProfile end
            p = UnimplementedInfectiousnessProfile()
            state = mk_state(DiseaseProgression(
                exposure=Int16(1), infectiousness_onset=Int16(3), recovery=Int16(20)))
            @test_throws ErrorException calculate_infectiousness(p, state, ind, Int16(5), rng)
        end

        @testset "BetaInfectiousness" begin
            # infectious window is [1, 1+dur)
            beta_state(dur; sym=-1, sev_on=-1, sev_off=-1, crit_on=-1, crit_off=-1) =
                mk_state(DiseaseProgression(
                    exposure=Int16(0), infectiousness_onset=Int16(1),
                    symptom_onset=Int16(sym),
                    severeness_onset=Int16(sev_on), severeness_offset=Int16(sev_off),
                    critical_onset=Int16(crit_on), critical_offset=Int16(crit_off),
                    recovery=Int16(1 + dur)))
            beta_curve(p, st, dur) = [Int(calculate_infectiousness(p, st, ind, Int16(t), rng)) for t in 1:dur]

            bp = BetaInfectiousness(time_to_peak=2.0, concentration=7.0)

            # validation
            @test_throws ArgumentError BetaInfectiousness(time_to_peak=0.0)
            @test_throws ArgumentError BetaInfectiousness(concentration=2.0)
            @test_throws ArgumentError BetaInfectiousness(level=Int8(101))
            @test_throws ArgumentError BetaInfectiousness(severe_factor=-1.0)

            # the defining property: the peak sits at the same tick whatever the duration,
            # while the decay stretches to fill the window
            tail_ends = Int[]
            for dur in (10, 20, 40, 100)
                c = beta_curve(bp, beta_state(dur), dur)
                @test argmax(c) - 1 == 2          # peak 2 ticks after infectiousness onset
                @test maximum(c) == 100           # scaled so the peak is `level`
                push!(tail_ends, maximum([i for i in eachindex(c) if c[i] >= 5]; init=0))
            end
            @test issorted(tail_ends)
            @test tail_ends[end] > 3 * tail_ends[1]

            # shape within one window
            c = beta_curve(bp, beta_state(10), 10)
            @test c[1] > 0                         # sheds from the onset tick on
            @test issorted(c[1:3])                 # rises to the peak
            @test issorted(c[3:end], rev=true)     # and decays after it
            @test c[end] <= 2                      # ~zero approaching recovery

            # outside the infectious window
            st = beta_state(10)
            @test calculate_infectiousness(bp, st, ind, Int16(0), rng) == Int8(0)
            @test calculate_infectiousness(bp, st, ind, Int16(11), rng) == Int8(0)
            no_onset = mk_state(DiseaseProgression(
                exposure=Int16(0), infectiousness_onset=Int16(5), recovery=Int16(20)))
            @test calculate_infectiousness(bp, no_onset, ind, Int16(1), rng) == Int8(0)

            # an infection that ends before the peak still rises monotonically
            short = beta_curve(BetaInfectiousness(time_to_peak=20.0), beta_state(5), 5)
            @test issorted(short)
            @test maximum(short) > 0

            # stage factors scale the curve, and 1.0 everywhere leaves it untouched
            staged = beta_state(10, sym=4, sev_on=6, sev_off=9)
            base = beta_curve(bp, staged, 10)
            @test beta_curve(BetaInfectiousness(time_to_peak=2.0, concentration=7.0, severe_factor=1.0), staged, 10) == base
            halved = beta_curve(BetaInfectiousness(time_to_peak=2.0, concentration=7.0, severe_factor=0.5), staged, 10)
            @test all(halved[i] == base[i] for i in 1:5)          # before severeness onset
            @test all(halved[i] <= base[i] ÷ 2 + 1 for i in 7:9)  # during it

            # the default parameters are Beta(2, 5) for a 10-tick window
            let m = 2.0 / 10.0, spread = 7.0 - 2.0
                @test m * spread + 1 ≈ 2.0
                @test (1 - m) * spread + 1 ≈ 5.0
            end
        end

        @testset "next_infectiousness_change" begin
            st = mk_state(DiseaseProgression(
                exposure=Int16(1), infectiousness_onset=Int16(3), symptom_onset=Int16(5),
                severeness_onset=Int16(8), severeness_offset=Int16(20),
                critical_onset=Int16(10), critical_offset=Int16(15), recovery=Int16(25)))
            staged = StagedInfectiousness(asymptomatic=Int8(10), presymptomatic=Int8(30),
                symptomatic=Int8(70), severe=Int8(90), critical=Int8(100))

            # the level holds from `tick` up to the tick returned
            for p in (ConstantInfectiousness(), staged, BetaInfectiousness()), t in Int16(0):Int16(30)
                next = GEMS.next_infectiousness_change(p, st, t)
                @test next > t
                level = calculate_infectiousness(p, st, ind, t, rng)
                @test all(u -> calculate_infectiousness(p, st, ind, Int16(u), rng) == level, t:min(next - 1, 40))
            end

            # Constant and Staged wait for a threshold, Beta changes every tick while infectious
            @test GEMS.next_infectiousness_change(ConstantInfectiousness(), st, Int16(4)) == 25
            @test GEMS.next_infectiousness_change(staged, st, Int16(5)) == 8
            @test GEMS.next_infectiousness_change(BetaInfectiousness(), st, Int16(4)) == 5
            @test GEMS.next_infectiousness_change(BetaInfectiousness(), st, Int16(1)) == 3
            @test GEMS.next_infectiousness_change(ConstantInfectiousness(), st, Int16(25)) == typemax(Int16)
            # a profile without the method is due every tick
            @test GEMS.next_infectiousness_change(UnimplementedInfectiousnessProfile(), st, Int16(4)) == 5

            # the first of the ticks after `tick`; unset ticks never are
            @test next_tick_after(Int16(4), Int16(-1), Int16(9), Int16(6), Int16(4)) == 6
            @test next_tick_after(Int16(4), Int16(-1), Int16(2)) == typemax(Int16)
        end

    end

end
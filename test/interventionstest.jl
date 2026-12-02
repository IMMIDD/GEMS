import GEMS: MeasureEntry, EventQueue, enqueue!, dequeue!, peek, peektick

# helpers to inspect what a measure resolved to: built-in measures now trigger their
# follow-up directly (enqueuing events) and return nothing, so drain the queue to check
gems_focal(e::GEMS.IMeasureEvent) = e.individual
gems_focal(e::GEMS.SMeasureEvent) = e.setting

function drain_events!(eq)
    evs = GEMS.Event[]
    while !isempty(eq)
        push!(evs, dequeue!(eq))
    end
    return evs
end

# distinct focal objects the queued follow-up events were triggered for
followup_focals(evs) = unique(gems_focal.(evs))

# true if there is at least one event and every event carries a measure from strategy `str`
function events_from_strategy(evs, str)
    sm = [measure(me) for me in measures(str)]
    return !isempty(evs) && all(e -> any(m -> m === e.measure, sm), evs)
end

# logs an infection without putting it into the infectee's cache, as if it had already ended
function log_ended_infection!(sim, infectee, infecter, exposure, onset, recovery)
    logger = GEMS.infectionlogger(sim)
    log!(logger, GEMS.reserve_infection_ids!(logger, 1), Int32(infecter), id(infectee), Int8(1), Int8(1), Int16(exposure),
        Int16(onset), Int16(-1), Int16(-1), Int16(-1), Int16(-1), Int16(-1), Int16(recovery),
        Int32(0), 'h', Int32(0), Int32(0))
end

@testset "Interventions" begin
    #setup of the simulation object:
    sim = Simulation()

    #setup of the strategies
    condition = (_) -> true
    i_strategy = IStrategy("i_strategy", sim, condition=condition)
    s_strategy = SStrategy("s_strategy", sim, condition=condition)

    @test length(sim.strategies) == 2

    #define Individuals and settings
    i = Individual(id=1, sex=0, age=31)
    fake_membership!(population(sim), i, Household, 1)
    i2 = Individual(id=4, age=10, sex=1)
    indis = [Individual(id=j, age=18, sex=1) for j in range(0, 3)]
    indis2 = [Individual(id=j, age=18, sex=1) for j in range(0, 3)]
    rs = RandomSampling()
    gs = GlobalSetting(individuals=indis, contact_sampling_method=rs)
    gs2 = GlobalSetting(individuals=indis2, contact_sampling_method=rs)

    #setup trigger
    symptom_trigger = SymptomTrigger(i_strategy)
    add_symptom_trigger!(sim, symptom_trigger)

    hospitalization_trigger = HospitalizationTrigger(i_strategy)
    add_hospitalization_trigger!(sim, hospitalization_trigger)

    i_tick_trigger = ITickTrigger(i_strategy)
    add_tick_trigger!(sim, i_tick_trigger)

    s_tick_trigger = STickTrigger(School, s_strategy)
    add_tick_trigger!(sim, s_tick_trigger)

    @testset "IStrategy" begin
        @test i_strategy isa IStrategy
        @test name(i_strategy) === "i_strategy"
        @test measures(i_strategy) == MeasureEntry[]
        @test GEMS.condition(i_strategy) isa GEMS.IPredicate
        @test GEMS.condition(i_strategy)(i) == true
        add_strategy!(sim, i_strategy)
        @test strategies(sim)[1] === i_strategy
    end

    @testset "SStrategy" begin
        @test s_strategy isa SStrategy
        @test name(s_strategy) === "s_strategy"
        @test measures(s_strategy) == MeasureEntry[]
        @test GEMS.condition(s_strategy) isa GEMS.SPredicate
        @test GEMS.condition(s_strategy)(gs) == true
        add_strategy!(sim, s_strategy)
        @test strategies(sim)[2] === s_strategy
    end

    @testset "Strategy Condition Getter and Base.show" begin
        sim_show = Simulation()

        # GEMS.condition(str::Strategy) is shadowed throughout this testset by the
        # local variable `condition = (_) -> true` defined at the top — the qualified
        # name must be used here to actually exercise the getter method.

        # default condition is x -> true: the stored function returns true for any input
        default_str = IStrategy("show_default", sim_show)
        @test GEMS.condition(default_str) isa GEMS.IPredicate
        @test GEMS.condition(default_str)(i) == true

        # non-trivial condition: the stored function preserves the predicate's logic
        age_str = IStrategy("show_age", sim_show, condition = i -> age(i) > 65)
        young = Individual(id=1, age=30, sex=1)
        elder = Individual(id=2, age=70, sex=1)
        @test GEMS.condition(age_str)(young) == false
        @test GEMS.condition(age_str)(elder) == true

        # same for SStrategy
        s_default_str = SStrategy("show_s_default", sim_show)
        @test GEMS.condition(s_default_str) isa GEMS.SPredicate
        @test GEMS.condition(s_default_str)(gs) == true

        # Base.show with no measures: output contains type name and strategy name
        output_empty = @capture_out show(default_str)
        @test occursin("IStrategy", output_empty)
        @test occursin("show_default", output_empty)

        # Base.show with measures: each measure appears with its offset
        add_measure!(default_str, SelfIsolation(7))
        add_measure!(default_str, SelfIsolation(14), offset = 2)
        output_measures = @capture_out show(default_str)
        @test occursin("IStrategy", output_measures)
        @test occursin("SelfIsolation", output_measures)
        @test occursin("0:", output_measures)
        @test occursin("2:", output_measures)
    end

    @testset "Conditions may take the simulation" begin
        df = DataFrame(id = Int32.(1:2), age = Int8[30, 31], sex = Int8[1, 1], household = Int32[1, 2])
        pop = Population(df)
        assign_settings!(pop, individuals(pop)[1], Office => 1)
        sim_c = Simulation(population = pop)
        worker, other = individuals(sim_c)

        # 2-arg accessors like `is_working` are bound to the simulation
        str = IStrategy("workers", sim_c, condition = is_working)
        @test GEMS.condition(str)(worker) && !GEMS.condition(str)(other)
        add_measure!(str, SelfIsolation(1), condition = is_working, delay = (i, sim) -> is_working(i, sim) ? 2 : 0)
        entry = measures(str)[end]
        @test entry.condition(worker) && !entry.condition(other)
        @test entry.delay(worker) == 2 && entry.delay(other) == 0
        fm = FindMembers(str, selectionfilter = is_working)
        @test GEMS.selectionfilter(fm)(worker) && !GEMS.selectionfilter(fm)(other)
        s_str = SStrategy("busy", sim_c, condition = (s, sim) -> !isempty(individuals(s, sim)))
        @test GEMS.condition(s_str)(households(sim_c)[1])
        # a method for one setting type is enough for a setting condition
        @test SStrategy("households only", sim_c, condition = (h::Household) -> true) isa SStrategy

        # one that cannot take the focal object fails at setup, not mid-run
        @test_throws ArgumentError IStrategy("bad", sim_c, condition = (h::Household) -> true)
        @test_throws ArgumentError add_measure!(str, SelfIsolation(1), delay = (h::Household) -> 1)
        @test_throws ArgumentError FindMembers(str, selectionfilter = (h::Household) -> true)
    end

    @testset "SelfIsolation Measure" begin
        self_isolation = SelfIsolation(14)
        add_measure!(i_strategy, self_isolation)

        @test i_strategy.measures[1].measure === self_isolation
        @test duration(self_isolation) == 14

        process_measure(sim, i, self_isolation)
        #@test isquarantined(i) == true TODO
    end

    @testset "Cancel SelfIsolation Measure" begin
        cancel_self_isolation = CancelSelfIsolation()
        add_measure!(i_strategy, cancel_self_isolation)

        @test length(i_strategy.measures) == 2
        @test i_strategy.measures[2].measure === cancel_self_isolation

        process_measure(sim, i, cancel_self_isolation)
        @test isquarantined(i) == false
    end

    @testset "Find Setting" begin

        find_setting = FindSetting(Household, s_strategy)
        add_measure!(i_strategy, find_setting)

        @test settingtype(find_setting) === Household
        @test follow_up(find_setting) === s_strategy

        #test processing find_setting measure: it triggers the follow-up directly for the
        #resolved setting, so inspect the enqueued events (use a fresh, non-empty follow-up)
        fs_fu = SStrategy("find_setting_fu", sim)
        add_measure!(fs_fu, CloseSetting())
        find_setting_proc = FindSetting(Household, fs_fu)
        eq = queued_events(sim)
        empty!(eq)
        @test process_measure(sim, i, find_setting_proc) === nothing
        evs = drain_events!(eq)
        @test length(followup_focals(evs)) == 1
        @test typeof(followup_focals(evs)[1]) === Household
        @test events_from_strategy(evs, fs_fu)

    end

    @testset "Find Setting Members" begin
        find_setting_members = FindSettingMembers(Household, i_strategy)
        find_setting_members2 = FindSettingMembers(Household, i_strategy, nonself=true)
        add_measure!(i_strategy, find_setting_members)

        @test length(i_strategy.measures) == 4
        @test i_strategy.measures[4].measure === find_setting_members

        @test settingtype(find_setting_members) === Household
        @test follow_up(find_setting_members) === i_strategy
        @test find_setting_members.nonself == false
        @test GEMS.nonself(find_setting_members) == false
        @test find_setting_members2.nonself == true

        #setup to test process measure
        pop = Population(n=5, avg_household_size=5, avg_school_size=1, rng = Xoshiro())
        sim2 = Simulation(population=pop)
        i_strategy2 = IStrategy("i_strategy2", sim2)
        find_setting_members3 = FindSettingMembers(Household, i_strategy2)

        #test process measure: members now get the follow-up triggered directly
        add_measure!(i_strategy2, SelfIsolation(Int16(1)))   # sentinel so events are enqueued
        individuals_from_sim = individuals(sim2)
        eq2 = queued_events(sim2)
        empty!(eq2)
        @test process_measure(sim2, first(individuals_from_sim), find_setting_members3) === nothing
        evs = drain_events!(eq2)
        @test Set(followup_focals(evs)) == Set(individuals_from_sim)
        @test events_from_strategy(evs, i_strategy2)
    end

    @testset "Find Settings" begin
        df = DataFrame(id = Int32.(1:3), age = Int8.(30:32), sex = Int8.(ones(3)),
                       household = Int32[1, 2, 2], office = Int32[1, 1, 2])
        pop = Population(df)
        a = individuals(pop)[1]
        # a also lives in household 2 and works in office 2
        assign_settings!(pop, a, Household => 2, Office => 2)
        sim4 = Simulation(population = pop)
        fu = SStrategy("find_settings_fu", sim4)
        add_measure!(fu, CloseSetting())
        eq = queued_events(sim4)
        empty!(eq)

        # FindSetting acts on the primary, or on the setting it is given
        process_measure(sim4, a, FindSetting(Household, fu))
        @test followup_focals(drain_events!(eq)) == [households(sim4)[1]]
        process_measure(sim4, a, FindSetting(Household, fu), Int32(2))
        @test followup_focals(drain_events!(eq)) == [households(sim4)[2]]

        # FindSettingMembers likewise
        i_fu = IStrategy("find_members_fu", sim4)
        add_measure!(i_fu, SelfIsolation(Int16(1)))   # sentinel so events are enqueued
        process_measure(sim4, a, FindSettingMembers(Household, i_fu), Int32(2))
        @test Set(followup_focals(drain_events!(eq))) == Set(individuals(households(sim4)[2]))

        # FindAllSettings acts on every setting of the type; the queue, not the measure, orders them
        fs = FindAllSettings(Office, fu)
        @test settingtype(fs) === Office
        @test follow_up(fs) === fu
        process_measure(sim4, a, fs)
        @test Set(id.(followup_focals(drain_events!(eq)))) == Set(Int32[1, 2])

        # without a settings file the offices belong to no department: a clear error, and nothing to find
        @test_throws ArgumentError getsetting(a, sim4, Department)
        @test isempty(setting_ids(a, Department, sim4))
        process_measure(sim4, a, FindSetting(Department, fu))
        process_measure(sim4, a, FindSettingMembers(Department, i_fu))
        @test isempty(eq)

        # a container is found above each setting and handed over once
        mktempdir() do dir
            path = joinpath(dir, "pop.csv")
            mpath = joinpath(dir, "extra.csv")
            spath = joinpath(dir, "settings.jld2")
            CSV.write(path, df)
            CSV.write(mpath, DataFrame(id = Int32[1], setting_type = ["Office"], setting_id = Int32[2]))
            # both offices in one department
            jldsave(spath; data = Dict(
                :Office => DataFrame(id = Int32[1, 2], contained = Int32[1, 1]),
                :Department => DataFrame(id = Int32[1], contains = [Int32[1, 2]])))
            sim5 = Simulation(population = path, membershipsfile = mpath, settingsfile = spath)
            a5 = individuals(sim5)[1]
            @test setting_ids(a5, Office, sim5) == Int32[1, 2]
            @test setting_ids(a5, Department, sim5) == Int32[1]
            # in two departments, the primary office's comes first
            jldsave(joinpath(dir, "settings2.jld2"); data = Dict(
                :Office => DataFrame(id = Int32[1, 2], contained = Int32[2, 1]),
                :Department => DataFrame(id = Int32[1, 2], contains = [Int32[2], Int32[1]])))
            sim6 = Simulation(population = path, membershipsfile = mpath, settingsfile = joinpath(dir, "settings2.jld2"))
            @test setting_ids(individuals(sim6)[1], Department, sim6) == Int32[2, 1]

            dept_fu = SStrategy("find_departments_fu", sim5)
            add_measure!(dept_fu, CloseSetting())
            eq5 = queued_events(sim5)
            empty!(eq5)
            process_measure(sim5, a5, FindAllSettings(Department, dept_fu))
            @test followup_focals(drain_events!(eq5)) == [settings(sim5, Department)[1]]

            # FindSetting and FindSettingMembers reach the department through the offices below it
            process_measure(sim5, a5, FindSetting(Department, dept_fu))
            @test followup_focals(drain_events!(eq5)) == [settings(sim5, Department)[1]]
            i_fu5 = IStrategy("find_department_members_fu", sim5)
            add_measure!(i_fu5, SelfIsolation(Int16(1)))   # sentinel so events are enqueued
            process_measure(sim5, a5, FindSettingMembers(Department, i_fu5))
            @test Set(followup_focals(drain_events!(eq5))) == Set(individuals(sim5))
            # the department belongs to no workplace: a clear error, and nothing to find
            @test_throws ArgumentError getsetting(a5, sim5, Workplace)
            process_measure(sim5, a5, FindSetting(Workplace, dept_fu))
            process_measure(sim5, a5, FindSettingMembers(Workplace, i_fu5))
            @test isempty(eq5)

            # measures on the department itself see a5, a member of both offices, once
            dept = settings(sim5, Department)[1]
            process_measure(sim5, dept, FindMembers(i_fu5))
            @test sort(id.(followup_focals(drain_events!(eq5)))) == id.(individuals(sim5))
            process_measure(sim5, dept, FindMembers(i_fu5, sample_size = 2, selectionfilter = i -> true))
            @test length(followup_focals(drain_events!(eq5))) == 2
            GEMS.apply_pool_test!(dept, TestType("PCR", id(first_pathogen(sim5)), sim5), sim5)
            @test only(GEMS.dataframe(GEMS.pooltestlogger(sim5)).no_of_individuals) == 3
        end
    end

    @testset "Testing" begin

        test = TestType("Test", id(first_pathogen(sim)), sim)
        test_measure = GEMS.Test("test", test)
        add_measure!(i_strategy, test_measure)
        add_testtype!(sim, test)
        @test testtypes(sim)[1] === test

        @test_throws ArgumentError TestType("Test", id(first_pathogen(sim)), sim, sensitivity=2.0)
        @test_throws ArgumentError TestType("Test", id(first_pathogen(sim)), sim, specificity=2.0)

        #Testtype Tests
        @test name(test) === "Test"
        @test pathogen_id(test) == id(first_pathogen(sim))
        @test sensitivity(test) == 1.0
        @test GEMS.specificity(test) == 1.0

        #Measure Tests
        @test length(i_strategy.measures) == 5
        @test i_strategy.measures[5].measure === test_measure

        @test name(test_measure) === "test"
        @test type(test_measure) === test
        @test positive_followup(test_measure) === nothing
        @test negative_followup(test_measure) === nothing
        @test GEMS.reportable(test_measure) == true

        #test with follow_up strategies
        test_measure2 = GEMS.Test("test", test, i_strategy, nothing, reportable=false)
        test_measure3 = GEMS.Test("test", test, nothing, i_strategy)
        test_measure4 = GEMS.Test("test", test, i_strategy, i_strategy)

        @test positive_followup(test_measure2) === i_strategy
        @test negative_followup(test_measure2) === nothing
        @test GEMS.reportable(test_measure2) === false
        @test positive_followup(test_measure3) === nothing
        @test negative_followup(test_measure3) === i_strategy
        @test positive_followup(test_measure4) === i_strategy
        @test negative_followup(test_measure4) === i_strategy

        #test with no input
        @test_throws ArgumentError begin
            test_measure5 = GEMS.Test()
        end

        i_test_neg = Individual(id=201, sex=0, age=31)
        fake_membership!(population(sim), i_test_neg, Household, 1)
        eq = queued_events(sim)
        empty!(eq)
        @test process_measure(sim, i_test_neg, test_measure3) === nothing   # negative result → negative follow-up
        evs = drain_events!(eq)
        @test followup_focals(evs) == [i_test_neg]
        @test events_from_strategy(evs, i_strategy)

        i_test_pos = Individual(id=202, sex=0, age=31)
        fake_membership!(population(sim), i_test_pos, Household, 1)
        infect!(i_test_pos, Int16(0), first_pathogen(sim), rng = Xoshiro())
        empty!(eq)
        @test process_measure(sim, i_test_pos, test_measure2) === nothing
        # positive result → positive follow-up
        evs2 = drain_events!(eq)
        @test followup_focals(evs2) == [i_test_pos]
        @test events_from_strategy(evs2, i_strategy)
    end

    @testset "Seroprevalence Testing" begin

        s_test = SeroprevalenceTestType("Sero Test", id(first_pathogen(sim)), sim)
        s_test_measure = GEMS.Test("test", s_test)
        add_measure!(i_strategy, s_test_measure)
        add_testtype!(sim, s_test)
        @test testtypes(sim)[3] == s_test
        println(testtypes(sim))

        @test_throws ArgumentError SeroprevalenceTestType("Test", id(first_pathogen(sim)), sim, sensitivity=2.0)
        @test_throws ArgumentError SeroprevalenceTestType("Test", id(first_pathogen(sim)), sim, specificity=2.0)

        #Testtype Tests
        @test name(s_test) == "Sero Test"
        @test pathogen_id(s_test) == id(first_pathogen(sim))
        @test sensitivity(s_test) == 1.0
        @test GEMS.specificity(s_test) == 1.0

        #Measure Tests
        @test length(i_strategy.measures) == 6
        @test i_strategy.measures[6].measure === s_test_measure

        @test name(s_test_measure) === "test"
        @test type(s_test_measure) === s_test
        @test positive_followup(s_test_measure) === nothing
        @test negative_followup(s_test_measure) === nothing
        @test GEMS.reportable(s_test_measure) == true

        #test with follow_up strategies
        s_test_measure2 = GEMS.Test("test", s_test, i_strategy, nothing, reportable=false)
        s_test_measure3 = GEMS.Test("test", s_test, nothing, i_strategy)
        s_test_measure4 = GEMS.Test("test", s_test, i_strategy, i_strategy)

        @test positive_followup(s_test_measure2) === i_strategy
        @test negative_followup(s_test_measure2) === nothing
        @test GEMS.reportable(s_test_measure2) === false
        @test positive_followup(s_test_measure3) === nothing
        @test negative_followup(s_test_measure3) === i_strategy
        @test positive_followup(s_test_measure4) === i_strategy
        @test negative_followup(s_test_measure4) === i_strategy

        #test with no input
        @test_throws ArgumentError begin
            s_test_measure5 = GEMS.Test()
        end

        i_sero = Individual(id=203, sex=0, age=31)
        fake_membership!(population(sim), i_sero, Household, 1)
        infect!(i_sero, Int16(0), first_pathogen(sim), rng = Xoshiro())
        GEMS.push_immunity!(immunity_registry(sim, i_sero), i_sero, id(first_pathogen(sim)), GEMS.IMMUNITY_SOURCE_NATURAL, Int16(0), GEMS.DEFAULT_VACCINE_ID)
        eq = queued_events(sim)
        empty!(eq)
        @test process_measure(sim, i_sero, s_test_measure2) === nothing   # positive result → positive follow-up
        evs = drain_events!(eq)
        @test followup_focals(evs) == [i_sero]
        @test events_from_strategy(evs, i_strategy)

    end

    @testset "Trace Infectious Contacts" begin
        trace_infectious = TraceInfectiousContacts(i_strategy)
        add_measure!(i_strategy, trace_infectious)

        @test length(i_strategy.measures) == 7
        @test i_strategy.measures[7].measure === trace_infectious

        @test success_rate(trace_infectious) == 1.0
        @test follow_up(trace_infectious) === i_strategy

        @test process_measure(sim, i, trace_infectious) === nothing

        @test_throws ArgumentError TraceInfectiousContacts(i_strategy, success_rate=2.0)
        @test success_rate(TraceInfectiousContacts(i_strategy, success_rate = 1)) === 1.0

        pop = Population(n=2, avg_household_size=2, avg_school_size=2, avg_office_size=2, rng = Xoshiro())
        sim3 = Simulation(population=pop, transmission_rate=1.0, household_contacts=1.0)
        i_strategy3 = IStrategy("i_strategy3", sim3)
        trace_infectious2 = TraceInfectiousContacts(i_strategy3, success_rate=1.0)
        ind1 = first(individuals(sim3))
        ind2 = individuals(sim3)[2]
        pid3 = id(first_pathogen(sim3))
        # ind1 is infectious from tick 1 and infects ind2 at tick 1; traced at tick 2
        set_progression!(ind1, DiseaseProgression(exposure=Int16(0), infectiousness_onset=Int16(1), recovery=Int16(20)), pid3)
        GEMS.increment!(sim3)
        infect!(ind2, Int16(1), first_pathogen(sim3), sim = sim3, infecter_id = id(ind1), rng = rng(sim3))
        # the trace reads the infection log, which only fills at the flush
        GEMS.flush_pending_infections!(sim3)
        GEMS.increment!(sim3)

        add_measure!(i_strategy3, SelfIsolation(Int16(1)))   # sentinel so the traced contact gets an event
        eq3 = queued_events(sim3)
        empty!(eq3)
        @test process_measure(sim3, ind1, trace_infectious2) === nothing
        evs = drain_events!(eq3)
        @test followup_focals(evs) == [ind2]
        @test events_from_strategy(evs, i_strategy3)

        # function-valued success_rate gets the days since the infection
        seen_dt = Int[]
        trace_fn = TraceInfectiousContacts(i_strategy3, success_rate = dt -> (push!(seen_dt, dt); 1.0))
        @test success_rate(trace_fn) isa GEMS.TraceRateFn
        empty!(eq3)
        process_measure(sim3, ind1, trace_fn)
        @test followup_focals(drain_events!(eq3)) == [ind2]
        @test seen_dt == [tick(sim3) - 1]

        # a zero rate traces no one
        empty!(eq3)
        process_measure(sim3, ind1, TraceInfectiousContacts(i_strategy3, success_rate = dt -> 0.0))
        @test isempty(drain_events!(eq3))

        # a rate outside 0-1 throws when the measure runs
        @test_throws ArgumentError process_measure(sim3, ind1, TraceInfectiousContacts(i_strategy3, success_rate = dt -> 2.0))

        # resample_contacts defaults
        @test resample_contacts(trace_infectious) == false
        @test first(settingtypes(trace_infectious)) === Household
        @test !any(in((GlobalSetting, Municipality)), settingtypes(trace_infectious))

        # by default, every type the simulation has, layers' and declared ones included, Household first
        GEMS.declare_setting_type!("TraceClub")
        mktempdir() do dir
            path, mpath, spath = joinpath(dir, "pop.csv"), joinpath(dir, "extra.csv"), joinpath(dir, "settings.jld2")
            CSV.write(path, DataFrame(id = Int32.(1:2), age = Int8[30, 31], sex = Int8[1, 1], household = Int32[1, 1], office = Int32[1, 1]))
            CSV.write(mpath, DataFrame(id = Int32[1], setting_type = ["TraceClub"], setting_id = Int32[1]))
            jldsave(spath; data = Dict(:Office => DataFrame(id = Int32[1], contained = Int32[1]),
                :Department => DataFrame(id = Int32[1], contains = [Int32[1]])))
            sim_t = Simulation(population = path, membershipsfile = mpath, settingsfile = spath)
            @test settingtypes(TraceInfectiousContacts(IStrategy("club", sim_t))) == DataType[Household, Office, Department, GEMS.DeclaredSetting{:TraceClub}]
        end

        # one household of five; the index is infectious from tick 1 and infected no one
        pop4 = Population(n=5, avg_household_size=5, avg_school_size=1, rng = Xoshiro())
        sim4 = Simulation(population=pop4, household_contacts=10.0)
        i_strategy4 = IStrategy("i_strategy4", sim4)
        add_measure!(i_strategy4, SelfIsolation(Int16(1)))   # sentinel so the traced contact gets an event
        inds4 = individuals(sim4)
        index4 = first(inds4)
        set_progression!(index4, DiseaseProgression(exposure=Int16(0), infectiousness_onset=Int16(1), recovery=Int16(20)), id(first_pathogen(sim4)))
        foreach(_ -> GEMS.increment!(sim4), 1:3)
        eq4 = queued_events(sim4)

        # without resampling, only infectees are traced
        empty!(eq4)
        process_measure(sim4, index4, TraceInfectiousContacts(i_strategy4, settingtypes = DataType[Household]))
        @test isempty(drain_events!(eq4))

        # with resampling, re-drawn household members are traced once each, never the index
        empty!(eq4)
        process_measure(sim4, index4, TraceInfectiousContacts(i_strategy4, resample_contacts = true, settingtypes = DataType[Household]))
        traced = followup_focals(drain_events!(eq4))
        @test !isempty(traced)
        @test allunique(traced)
        @test index4 ∉ traced
        @test all(c -> household_id(c, sim4) == household_id(index4, sim4), traced)

        # re-draws stop at the previous tick, as this tick's transmission has not run yet
        drawn = Int16[]
        process_measure(sim4, index4, TraceInfectiousContacts(i_strategy4, resample_contacts = true, settingtypes = DataType[Household],
            contact_filter = (s, t) -> (push!(drawn, t); true)))
        @test drawn == Int16[1, 2]

        # max_contacts caps the named contacts
        @test max_contacts(trace_infectious) == typemax(Int)
        @test_throws ArgumentError TraceInfectiousContacts(i_strategy4, max_contacts = -1)
        empty!(eq4)
        process_measure(sim4, index4, TraceInfectiousContacts(i_strategy4, resample_contacts = true, settingtypes = DataType[Household], max_contacts = 1))
        @test length(followup_focals(drain_events!(eq4))) == 1

        # lookback defaults
        @test lookback(trace_infectious) == 14
        @test_throws ArgumentError TraceInfectiousContacts(i_strategy4, lookback = 0)

        # a recovered index, infectious in ticks 1-6, infected one person at tick 2 and one at tick 5; it is now tick 10
        pop6 = Population(n=5, avg_household_size=5, avg_school_size=1, rng = Xoshiro())
        sim6 = Simulation(population=pop6, household_contacts=10.0)
        i_strategy6 = IStrategy("i_strategy6", sim6)
        add_measure!(i_strategy6, SelfIsolation(Int16(1)))   # sentinel so the traced contact gets an event
        recovered, early, late, never = individuals(sim6)[1:4]
        log_ended_infection!(sim6, recovered, -1, 0, 1, 6)
        log_ended_infection!(sim6, early, id(recovered), 2, 4, 9)
        log_ended_infection!(sim6, late, id(recovered), 5, 7, 12)
        foreach(_ -> GEMS.increment!(sim6), 1:10)
        eq6 = queued_events(sim6)

        # the ended infectious period is traced, within the lookback
        empty!(eq6)
        process_measure(sim6, recovered, TraceInfectiousContacts(i_strategy6))
        @test Set(followup_focals(drain_events!(eq6))) == Set([early, late])
        process_measure(sim6, recovered, TraceInfectiousContacts(i_strategy6, lookback = 6))
        @test followup_focals(drain_events!(eq6)) == [late]
        process_measure(sim6, recovered, TraceInfectiousContacts(i_strategy6, lookback = 3))
        @test isempty(drain_events!(eq6))

        # someone never infected traces no one
        process_measure(sim6, never, TraceInfectiousContacts(i_strategy6, resample_contacts = true))
        @test isempty(drain_events!(eq6))

        # a recovered index re-draws contacts in its ended infectious period
        process_measure(sim6, recovered, TraceInfectiousContacts(i_strategy6, resample_contacts = true, settingtypes = DataType[Household]))
        traced = followup_focals(drain_events!(eq6))
        @test early in traced && late in traced
        @test recovered ∉ traced
        @test all(c -> household_id(c, sim6) == household_id(recovered, sim6), traced)

        # an infection that ended this tick also re-draws only up to the previous tick
        recovered_today = individuals(sim6)[5]
        log_ended_infection!(sim6, recovered_today, -1, 3, 5, 10)
        drawn = Int16[]
        process_measure(sim6, recovered_today, TraceInfectiousContacts(i_strategy6, resample_contacts = true, settingtypes = DataType[Household],
            contact_filter = (s, t) -> (push!(drawn, t); true)))
        @test drawn == Int16.(5:9)

        # re-draws stop before the recovery tick, as it is not infectious
        drawn = Int16[]
        process_measure(sim6, recovered, TraceInfectiousContacts(i_strategy6, resample_contacts = true, settingtypes = DataType[Household],
            contact_filter = (s, t) -> (push!(drawn, t); true)))
        @test drawn == Int16.(1:5)

        # nor past the index's death
        recovered_today.death = Int16(7)
        drawn = Int16[]
        process_measure(sim6, recovered_today, TraceInfectiousContacts(i_strategy6, resample_contacts = true, settingtypes = DataType[Household],
            contact_filter = (s, t) -> (push!(drawn, t); true)))
        @test drawn == Int16.(5:6)

        # a dead infectee is not traced and takes no max_contacts slot
        empty!(eq6)
        GEMS.dead!(early, true)
        process_measure(sim6, recovered, TraceInfectiousContacts(i_strategy6))
        @test followup_focals(drain_events!(eq6)) == [late]
        process_measure(sim6, recovered, TraceInfectiousContacts(i_strategy6, max_contacts = 1))
        @test followup_focals(drain_events!(eq6)) == [late]
        process_measure(sim6, recovered, TraceInfectiousContacts(i_strategy6, resample_contacts = true, settingtypes = DataType[Household]))
        @test early ∉ followup_focals(drain_events!(eq6))

        # a contact_filter rejecting every tick re-draws nothing
        empty!(eq4)
        process_measure(sim4, index4, TraceInfectiousContacts(i_strategy4, resample_contacts = true,
            settingtypes = DataType[Household], contact_filter = (s, t) -> false))
        @test isempty(drain_events!(eq4))
        @test contact_filter(trace_infectious) isa GEMS.ContactFilterFn

        # an index without an active infection has no window to re-draw in
        empty!(eq4)
        process_measure(sim4, inds4[2], TraceInfectiousContacts(i_strategy4, resample_contacts = true, settingtypes = DataType[Household]))
        @test isempty(drain_events!(eq4))

        # an index that became infectious this tick has nothing to trace yet
        set_progression!(inds4[3], DiseaseProgression(exposure=Int16(0), infectiousness_onset=Int16(3), recovery=Int16(20)), id(first_pathogen(sim4)))
        process_measure(sim4, inds4[3], TraceInfectiousContacts(i_strategy4, resample_contacts = true, settingtypes = DataType[Household]))
        @test isempty(drain_events!(eq4))

        # infectees replace re-drawn contacts; two school years of two classes of four, the index is individual 1
        school_inds = [Individual(id=i, sex=1, age=10) for i in 1:16]
        scs = [SchoolClass(id=c, individuals=school_inds[4c-3:4c], contained=div(c - 1, 2) + 1, contact_sampling_method=ContactparameterSampling(1)) for c in 1:4]
        sys = [SchoolYear(id=y, contains=[2y - 1, 2y], contained=1, contact_sampling_method=ContactparameterSampling(1)) for y in 1:2]
        sc = SettingsContainer()
        add_types!(sc, [SchoolClass, SchoolYear])
        foreach(x -> add!(sc, x), scs)
        foreach(x -> add!(sc, x), sys)
        school_sim = Simulation()
        school_pop = Population(school_inds)
        foreach(i -> fake_membership!(school_pop, school_inds[i], SchoolClass, div(i - 1, 4) + 1), 1:16)
        school_sim.population = school_pop
        school_sim.settings = sc
        merge_infectees(last, ids, ticks, types) = GEMS._merge_infectees!(Dict{Int32, Int16}(last), Int32.(ids), Int16.(ticks),
            school_inds[1], school_sim, DataType[types...])

        # a missed classmate replaces the re-drawn non-infectee of the class
        @test merge_infectees(Dict(3 => 2, 9 => 1), [2], [4], [SchoolClass]) == Dict(2 => 4, 9 => 1)
        # an infectee the re-draw found replaces no one and keeps the later tick
        @test merge_infectees(Dict(2 => 3, 3 => 1), [2], [5], [SchoolClass]) == Dict(2 => 5, 3 => 1)
        # an infectee sharing no listed setting is added on top
        @test merge_infectees(Dict(3 => 2), [9], [4], [SchoolClass]) == Dict(3 => 2, 9 => 4)
        # a container type: an infectee from the other class of the same year replaces a re-drawn year member
        @test merge_infectees(Dict(3 => 2, 9 => 1), [5], [4], [SchoolYear]) == Dict(5 => 4, 9 => 1)
        # no re-drawn non-infectee to replace: added on top
        @test merge_infectees(Dict(2 => 1), [2, 3], [1, 2], [SchoolClass]) == Dict(2 => 1, 3 => 2)
        # two missed infectees, one contact to replace: the second is added on top
        @test merge_infectees(Dict(4 => 1), [2, 3], [1, 2], [SchoolClass]) == Dict(2 => 1, 3 => 2)
        # an infectee listed twice (two pathogens) replaces one contact and keeps the later tick
        @test merge_infectees(Dict(4 => 2), [2, 2], [1, 3], [SchoolClass]) == Dict(2 => 3)
        # listing the class before the year replaces a contact of the class, not one elsewhere in the year
        @test merge_infectees(Dict(3 => 2, 5 => 1), [2], [4], [SchoolClass, SchoolYear]) == Dict(2 => 4, 5 => 1)
        # an index in two classes shares its second class with the infectee too
        fake_membership!(school_pop, school_inds[1], SchoolClass, 2)
        @test merge_infectees(Dict(6 => 2, 9 => 1), [5], [4], [SchoolClass]) == Dict(5 => 4, 9 => 1)
    end

    @testset "Trace Source Contacts" begin
        # one household of five
        pop5 = Population(n=5, avg_household_size=5, avg_school_size=1, rng = Xoshiro())
        sim5 = Simulation(population=pop5, household_contacts=10.0)
        i_strategy5 = IStrategy("i_strategy5", sim5)
        add_measure!(i_strategy5, SelfIsolation(Int16(1)))   # sentinel so the traced contact gets an event
        source, index5, seeded, healthy = individuals(sim5)[1:4]
        pat5 = first_pathogen(sim5)

        trace_source = TraceSourceContacts(i_strategy5)
        @test success_rate(trace_source) == 1.0
        @test follow_up(trace_source) === i_strategy5
        @test lookback(trace_source) == 14
        @test resample_contacts(trace_source) == false
        @test first(settingtypes(trace_source)) === Household
        @test contact_filter(trace_source) isa GEMS.ContactFilterFn
        @test_throws ArgumentError TraceSourceContacts(i_strategy5, lookback = 0)
        @test_throws ArgumentError TraceSourceContacts(i_strategy5, success_rate = 2.0)
        @test success_rate(TraceSourceContacts(i_strategy5, success_rate = 1)) === 1.0

        # the source infects the index at tick 0; the seeded infection has no source; traced at tick 1
        infect!(index5, Int16(0), pat5, sim = sim5, infecter_id = id(source), rng = rng(sim5))
        infect!(seeded, Int16(0), pat5, sim = sim5, rng = rng(sim5))
        GEMS.flush_pending_infections!(sim5)
        GEMS.increment!(sim5)
        eq5 = queued_events(sim5)

        empty!(eq5)
        process_measure(sim5, index5, trace_source)
        @test followup_focals(drain_events!(eq5)) == [source]

        # no source for a seeded infection, nothing to trace back for someone never infected
        empty!(eq5)
        process_measure(sim5, seeded, trace_source)
        process_measure(sim5, healthy, trace_source)
        @test isempty(drain_events!(eq5))

        # with resampling, re-drawn household members are added, each once, never the index
        empty!(eq5)
        process_measure(sim5, index5, TraceSourceContacts(i_strategy5, resample_contacts = true, settingtypes = DataType[Household]))
        traced = followup_focals(drain_events!(eq5))
        @test source in traced
        @test allunique(traced)
        @test index5 ∉ traced
        @test all(c -> household_id(c, sim5) == household_id(index5, sim5), traced)

        # max_contacts caps the named contacts
        @test max_contacts(trace_source) == typemax(Int)
        @test_throws ArgumentError TraceSourceContacts(i_strategy5, max_contacts = -1)
        empty!(eq5)
        process_measure(sim5, index5, TraceSourceContacts(i_strategy5, resample_contacts = true, settingtypes = DataType[Household], max_contacts = 1))
        @test length(followup_focals(drain_events!(eq5))) == 1
        process_measure(sim5, index5, TraceSourceContacts(i_strategy5, max_contacts = 0))
        @test isempty(drain_events!(eq5))

        # re-draws stop at the previous tick, also for an index that is not infectious yet
        set_progression!(healthy, DiseaseProgression(exposure=Int16(0), infectiousness_onset=Int16(5), recovery=Int16(20)), id(pat5))
        drawn = Int16[]
        process_measure(sim5, healthy, TraceSourceContacts(i_strategy5, resample_contacts = true, settingtypes = DataType[Household],
            contact_filter = (s, t) -> (push!(drawn, t); true)))
        @test drawn == Int16[0]

        # nor past the index's death
        healthy.death = Int16(0)
        drawn = Int16[]
        process_measure(sim5, healthy, TraceSourceContacts(i_strategy5, resample_contacts = true, settingtypes = DataType[Household],
            contact_filter = (s, t) -> (push!(drawn, t); true)))
        @test isempty(drawn)
        empty!(eq5)

        # a recovered index traces the source of its ended infection
        recovered5 = individuals(sim5)[5]
        log_ended_infection!(sim5, recovered5, id(source), 0, 2, 4)
        process_measure(sim5, recovered5, trace_source)
        @test followup_focals(drain_events!(eq5)) == [source]

        # an infection older than the lookback is not traced
        GEMS.increment!(sim5)
        empty!(eq5)
        process_measure(sim5, index5, TraceSourceContacts(i_strategy5, lookback = 1))
        @test isempty(drain_events!(eq5))
    end

    @testset "Custom I Measure" begin
        measure_function = (i, sim) -> i.mandate_compliance = 0.7
        custom_i_measure = CustomIMeasure(measure_function)

        @test typeof(custom_i_measure.measure_logic) == typeof(measure_function)
        @test GEMS.measure_logic(custom_i_measure) === measure_function

        #test process_measure
        process_measure(sim, i, custom_i_measure)
        @test i.mandate_compliance == 0.7f0
    end

    @testset "Find Members" begin

        find_members = FindMembers(i_strategy)
        add_measure!(s_strategy, find_members)

        @test length(s_strategy.measures) == 1
        @test s_strategy.measures[1].measure === find_members

        @test follow_up(find_members) === i_strategy
        @test sample_size(find_members) == -1
        @test sample_fraction(find_members) == 1.0
        @test find_members.selectionfilter(i) == true

        #test optional arguments: 
        find_members2 = FindMembers(i_strategy, sample_size=2, selectionfilter=x -> x.age > 18)
        find_members3 = FindMembers(i_strategy, sample_fraction=0.5, selectionfilter=x -> x.age > 18)

        @test sample_size(find_members2) == 2
        @test find_members2.selectionfilter(i) == true
        @test find_members2.selectionfilter(i2) == false
        @test sample_fraction(find_members3) == 0.5

        #test processing measure: each found member gets the follow-up triggered directly
        eq = queued_events(sim)
        empty!(eq)
        @test process_measure(sim, gs, find_members) === nothing
        evs = drain_events!(eq)
        @test Set(followup_focals(evs)) == Set(indis)
        @test events_from_strategy(evs, i_strategy)

        # find_members2 filters to age > 18; all members are age 18, so no members → no follow-up
        empty!(eq)
        @test process_measure(sim, gs, find_members2) === nothing
        @test isempty(drain_events!(eq))

        expected_strategies = [
            "SelfIsolation",
            "CancelSelfIsolation",
            "FindSetting",
            "FindSettingMembers",
            "Test",
            "TraceInfectiousContacts",
            "Test"
        ]

        # the configured follow-up strategy (i_strategy) carries the expected measures
        strategy_names = map(x -> string(nameof(typeof(measure(x)))), getfield(i_strategy, :measures))
        @test length(strategy_names) == length(expected_strategies)
        @test all(name in strategy_names for name in expected_strategies)

        # find_members3 also filters to age > 18 → no members → no follow-up
        empty!(eq)
        @test process_measure(sim, gs, find_members3) === nothing
        @test isempty(drain_events!(eq))

        strategy_names = map(x -> string(nameof(typeof(measure(x)))), getfield(i_strategy, :measures))
        @test length(strategy_names) == length(expected_strategies)
        @test all(name in strategy_names for name in expected_strategies)

        #test errors thrown
        @test_throws ArgumentError begin
            find_members_false_sample_size = FindMembers(i_strategy, sample_size=-2)
        end
        @test_throws ArgumentError begin
            find_members_false_sample_fraction = FindMembers(i_strategy, sample_fraction=2.0)
        end
        @test_throws ArgumentError begin
            find_members_sample_size_and_sample_fraction = FindMembers(i_strategy, sample_size=1, sample_fraction=0.5)
        end
    end

    @testset "Change Contact Method Measure" begin
        contact_parameter_sampling = ContactparameterSampling(5)
        change_contact_method = ChangeContactMethod(contact_parameter_sampling)
        add_measure!(s_strategy, change_contact_method)

        @test length(s_strategy.measures) == 2
        @test s_strategy.measures[2].measure === change_contact_method

        @test sampling_method(change_contact_method) === contact_parameter_sampling

        @test contact_sampling_method(gs) === rs
        process_measure(sim, gs, change_contact_method)
        @test contact_sampling_method(gs) isa ContactparameterSampling
        @test contact_sampling_method(gs).contactparameter == 5.0
    end

    @testset "Close and Open Setting Measure" begin
        close_setting = CloseSetting()
        add_measure!(s_strategy, close_setting)

        @test length(s_strategy.measures) == 3
        @test s_strategy.measures[3].measure === close_setting

        @test gs.isopen == true
        process_measure(sim, gs, close_setting)
        @test gs.isopen == false

        open_setting = OpenSetting()
        add_measure!(s_strategy, open_setting)

        @test length(s_strategy.measures) == 4
        @test s_strategy.measures[4].measure === open_setting

        process_measure(sim, gs, open_setting)
        @test gs.isopen == true
    end

    @testset "Is Open Measure" begin
        is_open = IsOpen(positive_followup=s_strategy)
        s_strategy2 = SStrategy("SStrategy", sim)
        is_open2 = IsOpen(positive_followup=s_strategy2, negative_followup=s_strategy)
        is_open3 = IsOpen(negative_followup=s_strategy)
        add_measure!(s_strategy, is_open)

        @test length(s_strategy.measures) == 5
        @test s_strategy.measures[5].measure === is_open

        @test negative_followup(is_open) === nothing
        @test positive_followup(is_open) === s_strategy
        @test negative_followup(is_open2) === s_strategy
        @test positive_followup(is_open2) === s_strategy2
        @test negative_followup(is_open3) === s_strategy
        @test positive_followup(is_open3) === nothing

        #test processing measure
        eq = queued_events(sim)
        empty!(eq)
        @test process_measure(sim, gs, is_open) === nothing   # gs open → positive follow-up
        evs = drain_events!(eq)
        @test followup_focals(evs) == [gs]
        @test events_from_strategy(evs, s_strategy)

        close_setting = CloseSetting()
        process_measure(sim, gs, close_setting)               # closes gs (no follow-up)
        empty!(eq)
        @test process_measure(sim, gs, is_open) === nothing   # gs closed → negative follow-up is nothing
        @test isempty(drain_events!(eq))
    end

    @testset "Pool Test Measure" begin
        test = TestType("Test", id(first_pathogen(sim)), sim)
        pool_test = PoolTest("Pool Test", test)
        add_measure!(s_strategy, pool_test)

        @test length(s_strategy.measures) == 6
        @test s_strategy.measures[6].measure === pool_test

        @test name(pool_test) == "Pool Test"
        @test type(pool_test) === test
        @test positive_followup(pool_test) === nothing
        @test negative_followup(pool_test) === nothing

        #tests with follow_up strategies:
        pool_test2 = PoolTest("Pool Test", test, s_strategy, nothing)
        pool_test3 = PoolTest("Pool Test", test, nothing, s_strategy)
        pool_test4 = PoolTest("Pool Test", test, s_strategy, s_strategy)

        @test positive_followup(pool_test2) === s_strategy
        @test negative_followup(pool_test2) === nothing
        @test positive_followup(pool_test3) === nothing
        @test negative_followup(pool_test3) === s_strategy
        @test positive_followup(pool_test4) === s_strategy
        @test negative_followup(pool_test4) === s_strategy

        #test with no input
        @test_throws ArgumentError begin
            pool_test5 = PoolTest()
        end

        #test processing measure:
        eq = queued_events(sim)
        empty!(eq)
        @test process_measure(sim, gs, pool_test3) === nothing   # no infected → negative follow-up
        evs = drain_events!(eq)
        @test followup_focals(evs) == [gs]
        @test events_from_strategy(evs, s_strategy)

        for ind in indis
            infect!(ind, Int16(0), first_pathogen(sim), rng = Xoshiro())
        end
        empty!(eq)
        @test process_measure(sim, gs, pool_test2) === nothing   # infected → positive follow-up
        evs2 = drain_events!(eq)
        @test followup_focals(evs2) == [gs]
        @test events_from_strategy(evs2, s_strategy)
    end

    @testset "Vaccinate Measure" begin
        vacc_sim = Simulation()
        fu_strategy = IStrategy("i_strategy", vacc_sim)
        my_vaccine = Vaccine(id = Int8(1), name = "TestVax", target_pathogen_id = Int8(1))
        vacc_pid = target_pathogen_id(my_vaccine)

        # struct and accessors
        vacc_measure = Vaccinate(my_vaccine)
        vacc_with_followup = Vaccinate(my_vaccine, follow_up = fu_strategy)

        @test vaccine(vacc_measure) === my_vaccine
        @test follow_up(vacc_measure) === nothing
        @test follow_up(vacc_with_followup) === fu_strategy

        # vaccinate an individual
        ind_a = Individual(id = 10, sex = 0, age = 30)
        # vaccinate an individual
        ind_a = Individual(id = 10, sex = 0, age = 30)
        eqv = queued_events(vacc_sim)
        empty!(eqv)
        @test process_measure(vacc_sim, ind_a, vacc_measure) === nothing

        vacc_reg_a = immunity_registry(vacc_sim, ind_a)
        @test isvaccinated(ind_a, vacc_reg_a, vacc_pid) == true
        @test vaccine_id(ind_a, vacc_reg_a, vacc_pid) == id(my_vaccine)
        @test vaccination_tick(ind_a, vacc_reg_a, vacc_pid) == tick(vacc_sim)
        @test number_of_vaccinations(ind_a, vacc_reg_a, vacc_pid) == 1
        @test isempty(drain_events!(eqv))   # no follow_up configured

        # follow_up strategy is forwarded
        ind_b = Individual(id = 11, sex = 1, age = 25)
        add_measure!(fu_strategy, SelfIsolation(Int16(1)))   # sentinel so the follow-up enqueues
        empty!(eqv)
        @test process_measure(vacc_sim, ind_b, vacc_with_followup) === nothing

        vacc_reg_b = immunity_registry(vacc_sim, ind_b)
        @test isvaccinated(ind_b, vacc_reg_b, vacc_pid) == true
        evs_b = drain_events!(eqv)
        @test followup_focals(evs_b) == [ind_b]
        @test events_from_strategy(evs_b, fu_strategy)

        # re-vaccination increments dose count
        empty!(eqv)
        @test process_measure(vacc_sim, ind_a, vacc_measure) === nothing

        @test number_of_vaccinations(ind_a, immunity_registry(vacc_sim, ind_a), vacc_pid) == 2
        @test isempty(drain_events!(eqv))
        # measure round-trips through add_measure!
        vacc_strategy = IStrategy("vaccinate", vacc_sim)
        add_measure!(vacc_strategy, Vaccinate(my_vaccine))
 
        @test length(vacc_strategy.measures) == 1
        @test vacc_strategy.measures[1].measure isa Vaccinate
        @test vaccine(vacc_strategy.measures[1].measure) === my_vaccine
    end




    @testset "Test All Measure" begin
        test = TestType("Test", id(first_pathogen(sim)), sim)
        test_all = TestAll("Test All", test)
        add_measure!(s_strategy, test_all)

        @test length(s_strategy.measures) == 7
        @test s_strategy.measures[7].measure === test_all

        @test name(test_all) == "Test All"
        @test type(test_all) === test
        @test positive_followup(test_all) === nothing
        @test negative_followup(test_all) === nothing
        @test GEMS.reportable(test_all) == true

        #tests with follow_up strategies:
        test_all2 = TestAll("Test All", test, s_strategy, nothing)
        test_all3 = TestAll("Test All", test, nothing, s_strategy)
        test_all4 = TestAll("Test All", test, s_strategy, s_strategy, reportable=false)

        @test positive_followup(test_all2) === s_strategy
        @test negative_followup(test_all2) === nothing
        @test positive_followup(test_all3) === nothing
        @test negative_followup(test_all3) === s_strategy
        @test positive_followup(test_all4) === s_strategy
        @test negative_followup(test_all4) === s_strategy
        @test GEMS.reportable(test_all4) === false

        #test with no input
        @test_throws ArgumentError begin
            test_all5 = TestAll()
        end

        #test processing measure:
        eq = queued_events(sim)
        empty!(eq)
        @test process_measure(sim, gs2, test_all3) === nothing   # no infected → negative follow-up
        evs = drain_events!(eq)
        @test followup_focals(evs) == [gs2]
        @test events_from_strategy(evs, s_strategy)

        for ind in indis2
            infect!(ind, Int16(0), first_pathogen(sim), rng = Xoshiro())
        end
        empty!(eq)
        @test process_measure(sim, gs2, test_all2) === nothing   # infected → positive follow-up
        evs2 = drain_events!(eq)
        @test followup_focals(evs2) == [gs2]
        @test events_from_strategy(evs2, s_strategy)
    end

    @testset "Custom S Measure" begin
        measure_function = (s, simobj) -> (size(s) < 5 ? open!(s) : nothing)
        custom_s_measure = CustomSMeasure(measure_function)
        @test typeof(custom_s_measure.measure_logic) == typeof(measure_function)
        @test GEMS.measure_logic(custom_s_measure) === measure_function

        #test process_measure
        @test gs.isopen == false
        process_measure(sim, gs, custom_s_measure)
        @test gs.isopen == true
    end

    @testset "Symptom Trigger Closures Run Serially" begin
        counting_sim = Simulation(pop_size = 1000, seed = 7)
        conditions = Ref(0)
        processed = Ref(0)
        counting = IStrategy("count", counting_sim, condition = i -> (conditions[] += 1; true))
        add_measure!(counting, CustomIMeasure((i, s) -> (processed[] += 1)))
        add_symptom_trigger!(counting_sim, SymptomTrigger(counting))
        run!(counting_sim, with_progressbar = false)
        # the plain counter in the condition loses no updates against the one in the serial measure
        @test conditions[] > 0
        @test conditions[] == processed[]
        @test all(isempty, counting_sim.staging_buffers.newly_symptomatic)

        # reset! drops people still waiting to fire
        push!(counting_sim.staging_buffers.newly_symptomatic[1], first(individuals(counting_sim)))
        GEMS.reset!(counting_sim)
        @test all(isempty, counting_sim.staging_buffers.newly_symptomatic)
    end

    @testset "Tick Trigger Closures" begin
        @testset "Flags" begin
            flag_sim = Simulation(pop_size = 100, seed = 7)
            no_closures = IStrategy("no closures", flag_sim)
            add_measure!(no_closures, SelfIsolation(1))
            @test no_closures.parallel_trigger
            @test !IStrategy("condition", flag_sim, condition = i -> true).parallel_trigger
            @test IStrategy("marked", flag_sim, condition = i -> true, threadsafe = true).parallel_trigger
            # an entry condition runs at processing time, so it does not count
            entry_condition = IStrategy("entry condition", flag_sim)
            add_measure!(entry_condition, SelfIsolation(1), condition = i -> true)
            @test entry_condition.parallel_trigger
            marked_delay = IStrategy("marked delay", flag_sim)
            add_measure!(marked_delay, SelfIsolation(1), delay = i -> 0, threadsafe = true)
            @test marked_delay.parallel_trigger
            # a later measure with an unmarked delay turns it off
            add_measure!(marked_delay, SelfIsolation(1), delay = i -> 0)
            @test !marked_delay.parallel_trigger
        end

        large_sim = Simulation(pop_size = GEMS.TICK_TRIGGER_THREADING_MIN + 1000, seed = 7)

        @testset "Individual Closures" begin
            # an unmarked closure runs serially: its plain counter loses no updates
            calls = Ref(0)
            counting = IStrategy("count", large_sim, condition = i -> (calls[] += 1; false))
            GEMS.trigger(ITickTrigger(counting), large_sim)
            @test calls[] == length(individuals(large_sim))

            # marked closures run on the owners, unmarked ones here; both reach the same people
            function tested_ids(str, test_type)
                GEMS.trigger(ITickTrigger(str), large_sim)
                GEMS.process_events!(large_sim)
                df = dataframe(testlogger(large_sim))
                return sort(df.id[df.test_type .== test_type])
            end
            named_test_type(name) = TestType(name, pathogen(large_sim), large_sim)
            unmarked = IStrategy("unmarked", large_sim, condition = i -> isodd(id(i)))
            add_measure!(unmarked, GEMS.Test("unmarked", named_test_type("unmarked")))
            marked = IStrategy("marked", large_sim, condition = i -> isodd(id(i)), threadsafe = true)
            add_measure!(marked, GEMS.Test("marked", named_test_type("marked")))
            marked_ids = tested_ids(marked, "marked")
            @test !isempty(marked_ids)
            @test marked_ids == tested_ids(unmarked, "unmarked")
        end

        @testset "Setting Closures" begin
            # marked and unmarked setting closures queue the same events in the same order
            function queued_settings(str)
                many = repeat(households(large_sim), 3)
                @test length(many) >= GEMS.TICK_TRIGGER_THREADING_MIN
                GEMS._trigger_all!(str, many, large_sim)
                @test all(isempty, GEMS._parallel_lane(large_sim).staged_setting_events)
                bucket(q) = [id(e.setting) for e in q.s_buckets[tick(large_sim) + 1]]
                ids = (lane = bucket(GEMS._setting_queue(large_sim)), serial = bucket(GEMS.event_queue(large_sim)))
                empty!(queued_events(large_sim))
                return ids
            end
            setting_followup = IStrategy("setting follow-up", large_sim)
            unmarked_settings = SStrategy("unmarked", large_sim, condition = s -> isodd(id(s)))
            marked_settings = SStrategy("marked", large_sim, condition = s -> isodd(id(s)), threadsafe = true)
            for str in (unmarked_settings, marked_settings)
                add_measure!(str, FindMembers(setting_followup))
                add_measure!(str, CloseSetting())
            end
            @test !GEMS._can_thread_trigger(unmarked_settings)
            @test GEMS._can_thread_trigger(marked_settings)
            marked_settings_ids = queued_settings(marked_settings)
            @test !isempty(marked_settings_ids.lane) && !isempty(marked_settings_ids.serial)
            @test marked_settings_ids == queued_settings(unmarked_settings)
        end
    end

    @testset "Triggers" begin

        @test length(sim.symptom_triggers) == 1
        @test sim.symptom_triggers[1] === symptom_trigger
        @test length(sim.hospitalization_triggers) == 1
        @test sim.hospitalization_triggers[1] === hospitalization_trigger
        @test length(sim.tick_triggers) == 2
        @test sim.tick_triggers[1] === i_tick_trigger
        @test sim.tick_triggers[2] === s_tick_trigger

        @test strategy(symptom_trigger) === i_strategy
        @test strategy(hospitalization_trigger) === i_strategy
        @test strategy(i_tick_trigger) === i_strategy
        @test strategy(s_tick_trigger) === s_strategy

        @test switch_tick(i_tick_trigger) == -1
        @test interval(i_tick_trigger) == -1

        @test settingtype(s_tick_trigger) === School
        @test switch_tick(s_tick_trigger) == -1
        @test interval(s_tick_trigger) == -1

        #test different configurations of the tick trigger
        i_tick_trigger2 = ITickTrigger(i_strategy, switch_tick=Int16(20), interval=Int16(10))
        s_tick_trigger2 = STickTrigger(Office, s_strategy, switch_tick=Int16(20), interval=Int16(7))

        @test switch_tick(i_tick_trigger2) == 20
        @test interval(i_tick_trigger2) == 10

        @test settingtype(s_tick_trigger2) === Office
        @test switch_tick(s_tick_trigger2) == 20
        @test interval(s_tick_trigger2) == 7

        #test errors
        @test_throws ArgumentError ITickTrigger(i_strategy, switch_tick=Int16(-2))
        @test_throws ArgumentError ITickTrigger(i_strategy, interval=Int16(-2))

        @test_throws ArgumentError STickTrigger(DataType, s_strategy)
        @test_throws ArgumentError STickTrigger(Office, s_strategy, switch_tick=Int16(-2))
        @test_throws ArgumentError STickTrigger(Office, s_strategy, interval=Int16(-2))

        #test trigger function
        sim = Simulation()
        i = Individual(id=1, age=10, sex=1)
        i_measure_function = (i, sim) -> i.mandate_compliance = 0.4
        custom_i_measure = CustomIMeasure(i_measure_function)
        custom_i_strategy = IStrategy("custom i strategy", sim)
        add_measure!(custom_i_strategy, custom_i_measure)
        symptom_trigger = SymptomTrigger(custom_i_strategy)
        add_symptom_trigger!(sim, symptom_trigger)
        GEMS.trigger(symptom_trigger, i, sim)
        step!(sim)
        @test i.mandate_compliance == 0.4f0

        i.mandate_compliance = 0.5

        hospitalization_trigger = HospitalizationTrigger(custom_i_strategy)
        add_hospitalization_trigger!(sim, hospitalization_trigger)
        GEMS.trigger(hospitalization_trigger, i, sim)
        step!(sim)
        @test i.mandate_compliance == 0.4f0

        i_tick_trigger = ITickTrigger(custom_i_strategy)
        add_tick_trigger!(sim, i_tick_trigger)
        GEMS.trigger(i_tick_trigger, sim)
        step!(sim)
        for individual in individuals(sim)
            @test individual.mandate_compliance == 0.4f0
        end

        s_measure_function = (s, simobj) -> (size(s) > 5 ? close!(s) : nothing)
        custom_s_measure = CustomSMeasure(s_measure_function)
        custom_s_strategy = SStrategy("custom s strategy", sim)
        add_measure!(custom_s_strategy, custom_s_measure)
        s_tick_trigger = STickTrigger(Office, custom_s_strategy)
        add_tick_trigger!(sim, s_tick_trigger)
        GEMS.trigger(s_tick_trigger, sim)
        sim_settings = offices(sim)
        step!(sim)
        @test all(h -> (length(individuals(h)) <= 5 || !h.isopen), sim_settings)

        #test other return cases of trigger function        
        sim = Simulation()
        i = Individual(id=1, age=10, sex=1)
        i_measure_function = (i, sim) -> i.mandate_compliance = 0.4
        custom_i_measure = CustomIMeasure(i_measure_function)
        custom_i_strategy = IStrategy("custom i strategy", sim, condition=(_) -> false)
        add_measure!(custom_i_strategy, custom_i_measure)
        symptom_trigger = SymptomTrigger(custom_i_strategy)
        add_symptom_trigger!(sim, symptom_trigger)
        GEMS.trigger(symptom_trigger, i, sim)
        step!(sim)
        @test i.mandate_compliance == 0.0f0

        i.mandate_compliance = 0.5

        hospitalization_trigger = HospitalizationTrigger(custom_i_strategy)
        add_hospitalization_trigger!(sim, hospitalization_trigger)
        GEMS.trigger(hospitalization_trigger, i, sim)
        step!(sim)
        @test i.mandate_compliance == 0.5f0

        i_tick_trigger = ITickTrigger(custom_i_strategy)
        add_tick_trigger!(sim, i_tick_trigger)
        GEMS.trigger(i_tick_trigger, sim)
        step!(sim)
        for individual in individuals(sim)
            @test individual.mandate_compliance == 0.0f0
        end

        container = settingscontainer(sim)
        for setting_list in values(container.settings)
            for setting in setting_list
                if size(setting) >= 5
                    open!(setting)
                end
            end
        end
        s_measure_function = (s, simobj) -> (size(s) > 5 ? close!(s) : nothing)
        custom_s_measure = CustomSMeasure(s_measure_function)
        custom_s_strategy = SStrategy("custom s strategy", sim, condition=(_) -> false)
        add_measure!(custom_s_strategy, custom_s_measure)
        s_tick_trigger = STickTrigger(Office, custom_s_strategy)
        add_tick_trigger!(sim, s_tick_trigger)
        GEMS.trigger(s_tick_trigger, sim)
        sim_settings = offices(sim)
        step!(sim)
        @test all(h -> (length(individuals(h)) <= 5 || h.isopen), sim_settings)

        # a condition that cannot return a Bool is rejected when the strategy or measure is built
        sim = Simulation()
        @test_throws ArgumentError IStrategy("custom i strategy", sim, condition=(_) -> nothing)
        @test_throws ArgumentError SStrategy("custom s strategy", sim, condition=(_) -> nothing)
        @test_throws ArgumentError add_measure!(IStrategy("measure condition", sim), SelfIsolation(14), condition=(_) -> nothing)

        #test should_fire function
        @testset "Testing should_fire" begin
            sim = Simulation()
            strategy = IStrategy("i_strategy", sim)

            # Test 1: `tick < switch_tick(trigger)` → should return false
            trigger1 = ITickTrigger(strategy, switch_tick=Int16(10))
            @test should_fire(trigger1, Int16(5)) == false

            # Test 2: `switch_tick(trigger) == interval(trigger) == -1` → should return true
            trigger2 = ITickTrigger(strategy)
            @test should_fire(trigger2, Int16(5)) == true

            # Test 3: `switch_tick(trigger) == tick && interval(trigger) == -1` → should return true
            trigger3 = ITickTrigger(strategy, switch_tick=Int16(10))
            @test should_fire(trigger3, Int16(10)) == true

            # Test 4: `interval(trigger) > 0 && (tick - max(switch_tick(trigger), 0)) % interval(trigger) == 0` → should return true
            trigger4 = ITickTrigger(strategy, switch_tick=Int16(11), interval=Int16(12))
            @test should_fire(trigger4, Int16(11)) == true  # 11 - 11%12 = 11 - 11 = 0

            # Test 5: Default return → should return false
            trigger5 = ITickTrigger(strategy, switch_tick=Int16(1), interval=Int16(5))
            @test should_fire(trigger5, Int16(7)) == false  # 7 is not a multiple of 5 (interval)
        end

        #test should_fire(trigger, sim) which also consults the trigger-level condition
        @testset "Testing should_fire with trigger-level condition" begin
            sim = Simulation()
            strategy = IStrategy("i_strategy", sim)

            # default condition (always true) doesn't change scheduling behavior
            default_trigger = ITickTrigger(strategy)
            @test should_fire(default_trigger, sim) == true

            # a false condition suppresses firing even though the schedule is due
            gated_trigger = ITickTrigger(strategy, condition = s -> false)
            @test should_fire(gated_trigger, sim) == false
            @test GEMS.condition(gated_trigger)(sim) == false

            # the condition is irrelevant if the schedule itself isn't due yet
            future_trigger = ITickTrigger(strategy, switch_tick = Int16(10), condition = s -> true)
            @test should_fire(future_trigger, sim) == false

            # a non-boolean-returning condition is rejected when the trigger is built, same as strategy conditions
            @test_throws ArgumentError ITickTrigger(strategy, condition = s -> nothing)

            # STickTrigger supports the same trigger-level condition
            s_strategy = SStrategy("s_strategy", sim)
            gated_s_trigger = STickTrigger(Office, s_strategy, condition = s -> false)
            @test should_fire(gated_s_trigger, sim) == false
        end
    end

    @testset "Test Measure Events" begin
        sim = Simulation()
        i = Individual(id=1, sex=0, age=31)
        fake_membership!(population(sim), i, Household, 1)
        indis = [Individual(id=j, age=18, sex=1) for j in range(0, 3)]
        rs = RandomSampling()
        gs = GlobalSetting(individuals=indis, contact_sampling_method=rs)
        close!(gs)

        i_measure_function = (i, sim) -> i.mandate_compliance = 0.4
        custom_i_measure = CustomIMeasure(i_measure_function)
        custom_i_strategy = IStrategy("custom i strategy", sim)
        add_measure!(custom_i_strategy, custom_i_measure)

        s_measure_function = (s, simobj) -> (size(s) < 5 ? open!(s) : nothing)
        custom_s_measure = CustomSMeasure(s_measure_function)
        custom_s_strategy = SStrategy("custom s strategy", sim)
        add_measure!(custom_s_strategy, custom_s_measure)

        test = TestType("Test", id(first_pathogen(sim)), sim)
        test_measure = GEMS.Test("test", test, negative_followup=custom_i_strategy)
        test_all_measure = TestAll("test", test, negative_followup=custom_s_strategy)

        condition = (_) -> true

        i_measure_event = IMeasureEvent(i, test_measure, condition, sim)
        s_measure_event = SMeasureEvent(gs, test_all_measure, condition, sim)

        @test i_measure_event.individual === i
        @test i_measure_event.measure === test_measure
        @test i_measure_event.condition isa GEMS.IPredicate
        @test i_measure_event.condition(i) == true

        @test s_measure_event.setting === gs
        @test s_measure_event.measure === test_all_measure
        @test s_measure_event.condition isa GEMS.SPredicate
        @test s_measure_event.condition(gs) == true

        #test process_event
        GEMS.process_event(i_measure_event, sim)
        step!(sim)
        @test i.mandate_compliance == 0.4f0

        GEMS.process_event(s_measure_event, sim)
        step!(sim)
        @test gs.isopen === true

        #test different inputs
        condition2 = (_) -> false

        i_measure_event2 = IMeasureEvent(i, test_measure, condition2, sim)
        s_measure_event2 = SMeasureEvent(gs, test_all_measure, condition2, sim)

        @test GEMS.process_event(i_measure_event2, sim) === nothing
        @test GEMS.process_event(s_measure_event2, sim) === nothing


        i_measure_function2 = (i, sim) -> i.mandate_compliance = 0.5
        custom_i_measure2 = CustomIMeasure(i_measure_function2)

        s_measure_function2 = (s, simobj) -> (size(s) < 5 ? close!(s) : nothing)
        custom_s_measure2 = CustomSMeasure(s_measure_function2)

        i_measure_event3 = IMeasureEvent(i, custom_i_measure2, condition, sim)
        s_measure_event3 = SMeasureEvent(gs, custom_s_measure2, condition, sim)

        @test GEMS.process_event(i_measure_event3, sim) === nothing
        @test i.mandate_compliance == 0.5f0

        @test GEMS.process_event(s_measure_event3, sim) === nothing
        @test gs.isopen === false

        #test event queue
        @testset "Event Queue" begin
            eq = EventQueue()
            @test length(eq) == 0
            @test isempty(eq) === true

            # enqueue events at different ticks
            enqueue!(eq, s_measure_event, Int16(3))
            enqueue!(eq, i_measure_event, Int16(5))
            @test length(eq) == 2
            @test isempty(eq) === false

            # peek returns the next (earliest-tick) event without removing it
            @test peektick(eq) == Int16(3)
            @test peek(eq) === s_measure_event
            @test length(eq) == 2
            # peek is non-destructive and points at whatever dequeue! removes next
            @test peek(eq) === dequeue!(eq)
            @test length(eq) == 1

            # within a single tick bucket, peek matches the next dequeue! (FIFO order)
            enqueue!(eq, s_measure_event, Int16(5))
            @test peektick(eq) == Int16(5)
            @test peek(eq) === dequeue!(eq)

            # empty! removes all remaining events but keeps the queue reusable
            empty!(eq)
            @test length(eq) == 0
            @test isempty(eq) === true

            # queue still works after empty!: head resets and new events enqueue normally
            enqueue!(eq, i_measure_event, Int16(7))
            @test length(eq) == 1
            @test peektick(eq) == Int16(7)
            @test peek(eq) === i_measure_event

            # s events drain before i events when both are scheduled for the same tick
            empty!(eq)
            enqueue!(eq, i_measure_event, Int16(4))
            enqueue!(eq, s_measure_event, Int16(4))
            @test peektick(eq) == Int16(4)
            @test peek(eq) === s_measure_event
            @test dequeue!(eq) === s_measure_event
            @test dequeue!(eq) === i_measure_event

            # re-enqueueing into a slot that was just fully drained remains correct
            empty!(eq)
            enqueue!(eq, i_measure_event, Int16(2))
            dequeue!(eq)
            @test isempty(eq)
            enqueue!(eq, i_measure_event, Int16(2))
            @test length(eq) == 1
            @test peektick(eq) == Int16(2)
            @test dequeue!(eq) === i_measure_event

            # head is pulled back when an event is inserted into a tick the queue has
            # already advanced past
            empty!(eq)
            enqueue!(eq, i_measure_event, Int16(3))
            enqueue!(eq, i_measure_event, Int16(5))
            dequeue!(eq)
            dequeue!(eq)
            @test isempty(eq)
            enqueue!(eq, s_measure_event, Int16(3))
            @test length(eq) == 1
            @test peektick(eq) == Int16(3)
            @test dequeue!(eq) === s_measure_event

            # correctness is preserved across repeated empty!/re-enqueue cycles (exercises
            # free-list reuse: recycled bucket vectors must behave identically to fresh ones)
            for _ in 1:3
                empty!(eq)
                enqueue!(eq, i_measure_event, Int16(1))
                enqueue!(eq, s_measure_event, Int16(1))
                @test length(eq) == 2
                @test dequeue!(eq) === s_measure_event
                @test dequeue!(eq) === i_measure_event
                @test isempty(eq)
            end

            # events of one type and tick are dequeued in insertion order
            empty!(eq)
            enqueue!(eq, i_measure_event, Int16(2))
            enqueue!(eq, i_measure_event3, Int16(2))
            @test peek(eq) === i_measure_event
            @test dequeue!(eq) === i_measure_event
            @test dequeue!(eq) === i_measure_event3

            # same-tick follow-ups run after the events already queued for that tick
            order = Symbol[]
            fifo_followup = IStrategy("fifo followup", sim)
            add_measure!(fifo_followup, CustomIMeasure((ind, simobj) -> (push!(order, :followup); nothing)))
            ev_first = IMeasureEvent(i, CustomIMeasure((ind, simobj) -> (push!(order, :first); GEMS.trigger_strategy(fifo_followup, ind, simobj))), condition, sim)
            ev_second = IMeasureEvent(i, CustomIMeasure((ind, simobj) -> (push!(order, :second); nothing)), condition, sim)
            sim_eq = event_queue(sim)
            empty!(sim_eq)
            enqueue!(sim_eq, ev_first, Int16(tick(sim)))
            enqueue!(sim_eq, ev_second, Int16(tick(sim)))
            GEMS.process_due!(sim_eq, sim, tick(sim))
            @test order == [:first, :second, :followup]
            @test isempty(sim_eq)
        end
    end

    @testset "Scenarios" begin
        @testset "Self-Isolation" begin
            # everyone is symptomatic and should therefore self-isolate
            # for 14 days. With 10 initial infections and no transmission,
            # 10*14 total quarantine days should be recorded
            p = Pathogen(
                name = "COVID19",
                progressions = [Mild(
                    exposure_to_infectiousness_onset = 1,
                    infectiousness_onset_to_symptom_onset = 0,
                    symptom_onset_to_recovery = 7
                )],
                transmission_function = ConstantTransmissionRate(transmission_rate = 0.0) # no transmission
            )
            sim = Simulation(
                pop_size = 1000,
                pathogen = p,
                infected_fraction = 0.01) # 10 people infected at start
            
            # self-isolation strategy
            i_strategy = IStrategy("Self-Isolation Strategy", sim)
            add_measure!(i_strategy,  SelfIsolation(14))
            symptom_trigger = SymptomTrigger(i_strategy)
            add_symptom_trigger!(sim, symptom_trigger)
            
            run!(sim)
            rd = ResultData(sim)
            @test total_quarantines(rd) == 10*14
        end
    end
end
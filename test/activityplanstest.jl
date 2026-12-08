import GEMS: PlanEntry, ActivityPlanStore, plan_slot, plan_add!, plan_remove!, plan_entries,
    plan_length, plan_set_setting_id!, plan_set_member_index!, build_plans!, assign_settings!,
    assign_member_indices!, validate_plans, container_frame_index, membership_column,
    setting_type_index, setting_type_from_index, register_setting_type!, activity_plans,
    member_index, entry_scale, entry_active, entry_active!, plan_slots, set_scale!

# a registered and an unregistered setting type, for the type-index tests
struct PlanTestSettingA <: IndividualSetting end
struct PlanTestSettingB <: IndividualSetting end

# a setting that counts how often a member's scale is read
struct ScaleReadSetting <: IndividualSetting end
# its own char: its default 'S' would clash with infectionstest's SpreadTestSetting
register_setting_type!(ScaleReadSetting; char = 'Z')
const SCALE_READS = Ref(0)
GEMS._membership_scale(::ActivityPlanStore, ::Individual, ::ScaleReadSetting, ::GEMS.SettingsContainer; ignore_closures::Bool = false) =
    (SCALE_READS[] += 1; 1.0f0)

# a sampler with a contact rate whose draw weights GEMS doesn't know: members with even ids are drawn twice as often
struct WeightedTestSampler <: ContactSamplingMethod
    rate::Float64
end
function GEMS.sample_contacts!(indivs::Vector{Individual}, csm::WeightedTestSampler, setting::Setting, idx::Int,
        members::AbstractVector{Individual}, tick::Int16, rng::Xoshiro)
    for _ in 1:gems_rand(rng, Poisson(csm.rate))
        while true
            c = members[mod(idx + gems_rand(rng, 1:(length(members) - 1)) - 1, length(members)) + 1]
            (iseven(id(c)) || gems_rand(rng) < 0.5) && (push!(indivs, c); break)
        end
    end
    return indivs
end
GEMS.contact_rate(csm::WeightedTestSampler, setting::Setting, idx::Int, members::AbstractVector{Individual}, tick::Int16) =
    length(members) > 1 ? csm.rate : 0.0
GEMS.contact_rate_bound(csm::WeightedTestSampler) = csm.rate

# another sampler's draws and `replace` without its contact rate or traits, so scaled sampling takes the old path for it
struct PlainTestSampler{C<:ContactSamplingMethod} <: ContactSamplingMethod
    inner::C
end
GEMS.sample_contacts!(indivs::Vector{Individual}, csm::PlainTestSampler, setting::Setting, idx::Int,
        members::AbstractVector{Individual}, tick::Int16, rng::Xoshiro) =
    sample_contacts!(indivs, csm.inner, setting, idx, members, tick, rng)
GEMS.with_replacement(csm::PlainTestSampler) = GEMS.with_replacement(csm.inner)
GEMS.oversampling(csm::PlainTestSampler) = GEMS.oversampling(csm.inner)

# `csm` with `replace` and `oversample`, for the samplers that take them
with_replace(csm::ContactparameterSampling, replace, oversample) = ContactparameterSampling(csm.contactparameter, replace, oversample)
with_replace(::RandomSampling, replace, oversample) = RandomSampling(replace = replace, oversample = oversample)
with_replace(csm::PlainTestSampler, replace, oversample) = PlainTestSampler(with_replace(csm.inner, replace, oversample))
with_replace(csm, replace, oversample) = replace && oversample == 1 ? csm : error("$(typeof(csm)) takes no replace or oversample")

# more setting types than the membership mask has slots, and a container type, which gets none
for k in 1:13
    @eval struct $(Symbol("MaskTestSetting", k)) <: IndividualSetting end
end
struct MaskTestContainer <: ContainerSetting end

# setting types GEMS does not ship, for the name and char tests; none is registered by hand
@with_kw mutable struct RoundTripSetting <: IndividualSetting
    id::Int32
    individuals::Vector{Individual} = Individual[]
    contact_sampling_method::GEMS.ContactSamplingMethod = ContactparameterSampling(0)
    ags::AGS = AGS()
    isopen::Bool = true
    deceased::Int32 = 0
end
@with_kw mutable struct NameFoundSetting <: IndividualSetting
    id::Int32
    individuals::Vector{Individual} = Individual[]
    contact_sampling_method::GEMS.ContactSamplingMethod = ContactparameterSampling(0)
    ags::AGS = AGS()
    isopen::Bool = true
    deceased::Int32 = 0
end
struct NeverUsedSetting <: IndividualSetting end
# a custom type without the `deceased` field GEMS needs, and one with only an id and a sampling method (`add!` reads it)
@with_kw mutable struct NoDeceasedSetting <: IndividualSetting
    id::Int32
    individuals::Vector{Individual} = Individual[]
    contact_sampling_method::GEMS.ContactSamplingMethod = ContactparameterSampling(0)
    ags::AGS = AGS()
    isopen::Bool = true
end
@with_kw mutable struct IdOnlySetting <: IndividualSetting
    id::Int32
    contact_sampling_method::GEMS.ContactSamplingMethod = ContactparameterSampling(0)
end
# a custom type without `scale_bound`, whose members cannot have scales above 1
@with_kw mutable struct UnboundSetting <: IndividualSetting
    id::Int32
    individuals::Vector{Individual} = Individual[]
    contact_sampling_method::GEMS.ContactSamplingMethod = ContactparameterSampling(0)
    ags::AGS = AGS()
    isopen::Bool = true
    deceased::Int32 = 0
end
# a second type of the same name, as another package could define it
module PlanTestOther
    using GEMS
    struct RoundTripSetting <: GEMS.IndividualSetting end
end

@testset "Activity Plans" begin

    @testset "PlanEntry" begin
        e = PlanEntry(Office, Int32(7), Int32(3), 0.25)
        @test setting_id(e) == Int32(7)
        @test member_index(e) == Int32(3)
        @test setting_type_index(e) == setting_type_index(Office)
        @test entry_scale(e) == Float16(0.25)
        # a normal member by default
        @test entry_scale(PlanEntry(Household, Int32(1), Int32(1))) == Float16(1.0)
    end

    @testset "Setting type index" begin
        builtins = [Household, SchoolClass, SchoolYear, School, SchoolComplex,
                    Office, Department, Workplace, WorkplaceSite, Municipality, GlobalSetting]
        idxs = setting_type_index.(builtins)
        @test length(unique(idxs)) == length(builtins)
        @test all(t -> setting_type_from_index(setting_type_index(t)) === t, builtins)
        # Household leads the tuple, so it is always the first entry of a sorted plan
        @test setting_type_index(Household) == 0x01

        # user types are numbered past the built-ins, and registration is idempotent
        # its own char, so PlanTestSettingB keeps the default 'P'
        a = register_setting_type!(PlanTestSettingA; char = 'A')
        @test a > maximum(idxs)
        @test register_setting_type!(PlanTestSettingA) == a
        @test setting_type_from_index(a) === PlanTestSettingA
        # registering a built-in returns its generated index rather than a new one
        @test register_setting_type!(Household) == setting_type_index(Household)

        # an unregistered type has no index
        @test_throws ErrorException setting_type_index(PlanTestSettingB)
        # add_type! registers
        cntnr = SettingsContainer()
        add_type!(cntnr, PlanTestSettingB)
        @test setting_type_index(PlanTestSettingB) > maximum(idxs)
    end

    @testset "Entries stay sorted by type" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        # inserted out of type order on purpose
        for (T, sid) in ((Municipality, 40), (Household, 10), (Office, 20), (SchoolClass, 30))
            plan_add!(store, i, PlanEntry(T, Int32(sid), Int32(1)))
        end

        types = [setting_type_index(e) for e in plan_entries(store, i)]
        @test issorted(types)
        @test plan_length(i) == 4
        @test length(plan_entries(store, i)) == 4
        # Household sorts first, so it sits at the block start
        @test setting_id(first(plan_entries(store, i))) == Int32(10)
    end

    @testset "Scale bounds" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        t = setting_type_index(Office)
        @test GEMS._type_scale_bound(store, t) == 1.0f0
        plan_add!(store, i, PlanEntry(Office, Int32(20), Int32(1), 2.5))
        @test GEMS._type_scale_bound(store, t) == 2.5f0
        # lowering a scale keeps the bound; raising one raises it, as rounded into the entry
        GEMS._set_entry_scale!(store, i, Office, 20, 0.5)
        @test GEMS._type_scale_bound(store, t) == 2.5f0
        GEMS._set_entry_scale!(store, i, Office, 20, 3.0003)
        @test GEMS._type_scale_bound(store, t) == Float32(Float16(3.0003))
        @test GEMS._type_scale_bound(store, setting_type_index(Household)) == 1.0f0

        # a membership table's scales count from the start
        df = DataFrame(id = Int32.(1:2), age = Int8.(30:31), sex = Int8.(ones(2)),
                       household = Int32[1, 2], office = Int32[5, 6])
        table = DataFrame(id = Int32[1, 2], setting_type = ["Office", "Office"], setting_id = Int32[7, 8],
                          primary = [false, false], scale = [2.0, 0.5])
        @test GEMS._type_scale_bound(activity_plans(Population(df; memberships = table)), t) == 2.0f0
    end

    @testset "Membership mask" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        @test i.membership_mask == 0
        @test plan_slot(store, i, Household) == 0

        plan_add!(store, i, PlanEntry(Office, Int32(20), Int32(1)))
        plan_add!(store, i, PlanEntry(Household, Int32(10), Int32(1)))

        @test i.membership_mask ==
              GEMS._membership_bit(setting_type_index(Household)) |
              GEMS._membership_bit(setting_type_index(Office))

        # every slot the mask claims resolves to an entry of that type
        for T in (Household, Office)
            slot = plan_slot(store, i, T)
            @test slot != 0
            @test setting_type_index(store.entries[slot]) == setting_type_index(T)
        end
        @test plan_slot(store, i, SchoolClass) == 0

        # the id-qualified form only matches the setting it names
        @test plan_slot(store, i, Household, Int32(10)) == plan_slot(store, i, Household)
        @test plan_slot(store, i, Household, Int32(99)) == 0
    end

    @testset "Mask slots" begin
        slot(T) = GEMS._mask_slot(setting_type_index(T))
        # only types that can hold entries get a slot, ascending with the type index
        @test [slot(T) for T in (Household, SchoolClass, Office, Municipality)] == 1:4
        @test all(T -> slot(T) == 0,
            (SchoolYear, School, SchoolComplex, Department, Workplace, WorkplaceSite, GlobalSetting))
        register_setting_type!(MaskTestContainer)
        @test slot(MaskTestContainer) == 0

        # other test files register types for the whole session, so count from the slots taken
        types = [getfield(@__MODULE__, Symbol("MaskTestSetting", k)) for k in 1:13]
        # their names all start with 'M', so each needs its own char
        foreach(k -> register_setting_type!(types[k]; char = Char(0x2460 + k)), eachindex(types))
        slots = [slot(T) for T in types]
        slotted = filter(!iszero, slots)
        @test issorted(slotted) && allunique(slotted)
        @test all(s -> s > 4 && s <= GEMS.MEMBERSHIP_MASK_BITS, slotted)
        # at most 12 slots are left for custom types, so the 13th has none
        @test slots[end] == 0

        # a type without a slot falls back to the scan, and every lookup still agrees with it
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        nomask = types[end]
        plan_add!(store, i, PlanEntry(Household, Int32(10), Int32(1)))
        plan_add!(store, i, PlanEntry(nomask, Int32(7), Int32(1)))
        plan_add!(store, i, PlanEntry(Office, Int32(20), Int32(1)))
        @test count_ones(i.membership_mask) == 2
        for (T, sid) in ((Household, Int32(10)), (Office, Int32(20)), (nomask, Int32(7)))
            tidx = setting_type_index(T)
            @test setting_id(store.entries[plan_slot(store, i, T)]) == sid
            @test GEMS._plan_type_run(store, i, tidx) == GEMS._plan_type_run_scan(store, i, tidx)
        end
        # without it, the mask locates every entry again
        plan_remove!(store, i, plan_slot(store, i, nomask))
        @test GEMS._mask_locates_entries(i)
        @test setting_id(store.entries[plan_slot(store, i, Office)]) == Int32(20)

        # give the slots back, so later tests' custom types get them as when their file runs alone
        foreach(T -> GEMS.MASK_SLOTS[setting_type_index(T)] = 0, types)
        @test maximum(GEMS.MASK_SLOTS) < GEMS.MEMBERSHIP_MASK_BITS
    end

    @testset "Custom setting types by name and char" begin
        df = DataFrame(id = Int32.(1:4), age = Int8.(fill(30, 4)), sex = Int8.(ones(4)),
                       household = Int32[1, 1, 2, 2])
        # a first entry registers the type, logged as the upper-case first letter of its name
        pop = Population(df)
        foreach(ind -> assign_settings!(pop, ind, RoundTripSetting => 1), individuals(pop)[1:3])
        @test GEMS.setting_type_name(RoundTripSetting) == "RoundTripSetting"
        @test settingchar(RoundTripSetting(id = 1)) == 'R'
        cntnr = SettingsContainer()
        add_type!(cntnr, RoundTripSetting)
        @test settingstring('R', cntnr) == "RoundTripSetting"
        @test setting_type_names(cntnr)["R"] == "RoundTripSetting"
        @test setting_type_names(cntnr)["h"] == "Household"

        # reserved chars and a taken name are refused; clashes between custom types are checked per simulation
        @test_throws ArgumentError register_setting_type!(NeverUsedSetting; char = 'h')
        @test_throws ArgumentError register_setting_type!(NeverUsedSetting; char = '?')
        @test_throws ArgumentError register_setting_type!(PlanTestOther.RoundTripSetting; char = 'Ω')

        # saving and loading carry it by name and rebuild the same plans
        mktempdir() do dir
            path = joinpath(dir, "pop.csv")
            mpath = joinpath(dir, "memberships.csv")
            GEMS.save(pop, path; membershipsfile = mpath)
            loaded = Population(path; memberships = mpath)
            @test memberships(loaded) == memberships(pop)
            sim = Simulation(population = loaded, infected_fraction = 0.0)
            @test length(settings(sim, RoundTripSetting)) == 1
            @test length(individuals(settings(sim, RoundTripSetting)[1])) == 3
        end

        # a type only a membership table names is found by name and registered
        table = DataFrame(id = Int32[1, 2], setting_type = ["NameFoundSetting", "NameFoundSetting"],
                          setting_id = Int32[1, 1])
        found = Population(df; memberships = table)
        @test settingchar(NameFoundSetting(id = 1)) == 'N'
        @test length(memberships(found).id) == 2

        # a subtype nobody uses neither registers nor stops a simulation from building
        sim = Simulation(pop_size = 500, seed = 1)
        @test !(NeverUsedSetting in settingtypes(settingscontainer(sim)))
        @test_throws ErrorException setting_type_index(NeverUsedSetting)

        # results carry the names of their simulation's types, so an imported ResultData labels them by itself
        both = DataFrame(id = Int32[1, 2, 3], setting_type = ["RoundTripSetting", "NameFoundSetting", "NameFoundSetting"],
                         setting_id = Int32[1, 1, 1])
        sim = Simulation(population = Population(df; memberships = both), infected_fraction = 0.0)
        run!(sim)
        rd = ResultData(sim; style = "EssentialResultData")
        mktempdir() do dir
            exportJLD(rd, dir)
            imported = import_resultdata(joinpath(dir, "resultdata.jld2"))
            @test setting_type_names(imported)["R"] == "RoundTripSetting"
            @test setting_type_names(imported)["N"] == "NameFoundSetting"
        end
    end

    @testset "Custom setting types need the fields GEMS uses" begin
        # default chars, whichever types other tests registered: clashes only count within one container
        for (T, missing_fields) in ((NoDeceasedSetting, "`deceased`"), (IdOnlySetting, "`individuals`, `ags`, `isopen`, `deceased`"))
            sc = SettingsContainer()
            add_types!(sc, [T])
            GEMS.add!(sc, T(id = Int32(1)))
            err = try GEMS.build_pools!(sc); nothing catch e; e end
            @test err isa ErrorException && occursin(missing_fields, err.msg)
        end
    end

    @testset "Scales above 1 need a `scale_bound` field" begin
        df = DataFrame(id = Int32.(1:3), sex = Int8.(zeros(3)), age = Int8.(fill(30, 3)), household = Int32[1, 1, 2])
        scaled = DataFrame(id = Int32[1, 2], setting_type = ["UnboundSetting", "UnboundSetting"], setting_id = Int32[1, 1], scale = [1.0, 2.0])
        # building the settings, by the simulation or by hand
        @test_throws ArgumentError Simulation(population = Population(df; memberships = scaled), infected_fraction = 0.0)
        pop = Population(df; memberships = scaled)
        cntnr = SettingsContainer()
        add_types!(cntnr, [UnboundSetting])
        GEMS.add!(cntnr, UnboundSetting(id = Int32(1), individuals = individuals(pop)[1:2]))
        @test_throws ArgumentError assign_member_indices!(pop, cntnr)

        # scales up to 1 build; raising one, or adding a member above 1, throws
        sim = Simulation(population = Population(df; memberships = DataFrame(id = Int32[1, 2],
            setting_type = ["UnboundSetting", "UnboundSetting"], setting_id = Int32[1, 1], scale = [1.0, 0.5])), infected_fraction = 0.0)
        u = settings(sim, UnboundSetting)[1]
        a, _, c = individuals(sim)
        @test_throws ArgumentError set_scale!(sim, a, UnboundSetting, 1, 2.0)
        @test_throws ArgumentError add_member!(u, c, sim; scale = 3.0)
        @test length(individuals(u)) == 2
        set_scale!(sim, a, UnboundSetting, 1, 0.5)
        # and before the settings exist
        unbuilt = Population(df)
        assign_settings!(unbuilt, individuals(unbuilt)[1], UnboundSetting => 1)
        @test_throws ArgumentError set_scale!(unbuilt, individuals(unbuilt)[1], UnboundSetting, 1, 2.0)
    end

    @testset "Only types that hold members take entries" begin
        pop = Population(DataFrame(id = Int32[1], sex = Int8[0], age = Int8[8], household = Int32[1]))
        ind = individuals(pop)[1]
        @test_throws ArgumentError assign_settings!(pop, ind, School => 1)
        @test_throws ArgumentError assign_settings!(pop, ind, GlobalSetting => 1)
        @test plan_length(ind) == 1
    end

    @testset "add_member! refuses a full plan before storing" begin
        n = Int(typemax(Int8))
        df = DataFrame(id = Int32[1, 2], sex = Int8[0, 0], age = Int8[30, 30], household = Int32[1, 2], office = Int32[1, n])
        # person 1 fills their plan: a household and offices 1 to n - 1
        extra = DataFrame(id = fill(Int32(1), n - 2), setting_type = fill("Office", n - 2), setting_id = Int32.(2:(n - 1)))
        sim = Simulation(population = Population(df; memberships = extra), infected_fraction = 0.0)
        a, b = individuals(sim)
        @test GEMS.plan_length(a) == n
        last_office = settings(sim, Office)[n]
        @test_throws ArgumentError add_member!(last_office, a, sim)
        @test individuals(last_office) == [b]
    end

    @testset "Renamed setting ids keep each entry on its setting" begin
        # ids 0 and 1 become 1 and 2; person 2 holds both, so renaming 0 to 1 must not hit their old id 1
        df = DataFrame(id = Int32[1, 2], sex = Int8[0, 0], age = Int8[30, 30], household = Int32[1, 0])
        table = DataFrame(id = Int32[2], setting_type = ["Household"], setting_id = Int32[1])
        sim = @test_logs (:warn, r"not continuous") match_mode = :any Simulation(population = Population(df; memberships = table), infected_fraction = 0.0)
        a, b = individuals(sim)
        plans = GEMS.activity_plans(sim)
        @test setting_ids(a, Household, plans) == Int32[2]
        @test setting_ids(b, Household, plans) == Int32[1, 2]
        @test individuals(households(sim)[1]) == [b]
        @test GEMS.validate_plans(population(sim), settingscontainer(sim))
    end

    @testset "Indexing requires an entry for every member" begin
        # a hand-built household listing someone without an entry for it
        pop = Population(DataFrame(id = Int32[1, 2], sex = Int8[0, 0], age = Int8[30, 30], household = Int32[1, 1]))
        a, b = individuals(pop)
        cntnr = SettingsContainer()
        add_types!(cntnr, [Household])
        GEMS.add!(cntnr, Household(id = Int32(1), contact_sampling_method = RandomSampling(), individuals = [a, b]))
        GEMS.add!(cntnr, Household(id = Int32(2), contact_sampling_method = RandomSampling(), individuals = [a]))
        @test_throws ErrorException assign_member_indices!(pop, cntnr)
    end

    @testset "Custom setting types are ranked by name in each container" begin
        # registered against name order, with own chars since both names start with R
        zed = declare_setting_type!("RankZed"; char = 'ζ')
        alpha = declare_setting_type!("RankAlpha"; char = 'α')
        n = GEMS._N_BUILTIN_SETTING_TYPES
        both = SettingsContainer()
        add_types!(both, [Household, zed, alpha])
        @test GEMS._type_rank(both, Household) == setting_type_index(Household)
        @test GEMS._type_rank(both, alpha) == n + 1
        @test GEMS._type_rank(both, zed) == n + 2
        # another container ranks only its own types
        one = SettingsContainer()
        add_types!(one, [zed])
        @test GEMS._type_rank(one, zed) == n + 1
    end

    @testset "Custom entries are visited in name order" begin
        # registered against name order, so the global index would visit Zed first; own chars, since both start with V
        zed = declare_setting_type!("VisitZed"; char = 'ž')
        alpha = declare_setting_type!("VisitAlpha"; char = 'â')
        df = DataFrame(id = Int32.(1:2), sex = Int8.(zeros(2)), age = Int8.(fill(30, 2)), household = Int32[1, 1])
        table = DataFrame(id = Int32[1, 1, 2, 2], setting_type = ["VisitZed", "VisitAlpha", "VisitZed", "VisitAlpha"],
                          setting_id = Int32[1, 1, 1, 1])
        sim = Simulation(population = Population(df; memberships = table), infected_fraction = 0.0, seed = 1)
        order = DataType[]
        GEMS._foreach_spread_setting(individuals(sim)[1], sim, GEMS._draw_at_visit) do s, pos, drawn
            push!(order, typeof(s))
        end
        @test order == [Household, alpha, zed]
    end

    @testset "Runs do not depend on the types registered before" begin
        # one population under two pairs of names, registered in opposite orders, with the same chars
        declare_setting_type!("PairOneA"; char = 'ǎ'); declare_setting_type!("PairOneB"; char = 'ƀ')
        declare_setting_type!("PairTwoB"; char = 'ƀ'); declare_setting_type!("PairTwoA"; char = 'ǎ')
        n = 60
        df = DataFrame(id = Int32.(1:n), sex = Int8.(zeros(n)), age = Int8.(fill(30, n)), household = Int32.(1:n))
        function run_pair(a, b)
            table = DataFrame(id = Int32[1:n; 1:n], setting_type = [fill(a, n); fill(b, n)],
                              setting_id = Int32[cld.(1:n, 30); mod.(1:n, 2) .+ 1])
            sim = Simulation(population = Population(df; memberships = table), infected_fraction = 0.1, seed = 7)
            for T in (DeclaredSetting{Symbol(a)}, DeclaredSetting{Symbol(b)}), s in settings(sim, T)
                contact_sampling_method!(sim, s, ContactparameterSampling(2.0))
            end
            # an unrelated type registered between building and running
            declare_setting_type!("PairLater" * a)
            run!(sim)
            return dataframe(infectionlogger(sim))
        end
        first_run = run_pair("PairOneA", "PairOneB")
        second_run = run_pair("PairTwoA", "PairTwoB")
        @test nrow(first_run) > 6
        @test first_run == second_run
    end

    @testset "Setting chars are chosen per simulation" begin
        garden = declare_setting_type!("CharGarden")
        gym = declare_setting_type!("CharGym")
        # both ask for 'C': fine in separate simulations, not in one
        a = SettingsContainer(); add_type!(a, garden)
        b = SettingsContainer(); add_type!(b, gym)
        @test settingstring('C', a) == "CharGarden"
        @test settingstring('C', b) == "CharGym"
        @test_throws ArgumentError add_types!(SettingsContainer(), [garden, gym])
        # a later simulation may ask for another char, and earlier ones keep theirs
        declare_setting_type!("CharGarden"; char = 'Ŋ')
        c = SettingsContainer(); add_types!(c, [garden, gym])
        @test settingchar(garden(id = Int32(1)), c) == 'Ŋ'
        @test settingchar(garden(id = Int32(1)), a) == 'C'
        @test settingstring('C', c) == "CharGym"

        # a saved infection log names the types of the simulation that wrote it
        df = DataFrame(id = Int32.(1:2), sex = Int8.(zeros(2)), age = Int8.(fill(30, 2)), household = Int32[1, 1])
        table = DataFrame(id = Int32[1, 2], setting_type = ["CharGym", "CharGym"], setting_id = Int32[1, 1])
        sim = Simulation(population = Population(df; memberships = table), infected_fraction = 0.0, seed = 1)
        mktempdir() do dir
            path = joinpath(dir, "infections.jld2")
            save_JLD2(GEMS.infectionlogger(sim), path; setting_type_names = setting_type_names(settingscontainer(sim)))
            @test load(path, "setting_type_names")["C"] == "CharGym"
        end
    end

    @testset "Declared setting types" begin
        # a config section declares a type no struct defines, with its own sampling method
        cfg = TOML.parsefile(joinpath(pkgdir(GEMS), "data", "DefaultConf.toml"))
        cfg["Settings"]["Gym"] = Dict("contact_sampling_method" =>
            Dict("type" => "ContactparameterSampling", "parameters" => Dict("contactparameter" => 5.0)))
        cfg["Settings"]["Sauna"] = Dict("char" => "U")
        # one-person households, so infections can only happen at the gym
        n = 40
        df = DataFrame(id = Int32.(1:n), age = Int8.(fill(30, n)), sex = Int8.(ones(n)), household = Int32.(1:n))
        # everyone but the last goes to the gym
        table = DataFrame(id = Int32.(1:(n - 1)), setting_type = fill("Gym", n - 1), setting_id = Int32.(ones(n - 1)))

        mktempdir() do dir
            cfgpath = joinpath(dir, "config.toml")
            open(io -> TOML.print(io, cfg), cfgpath, "w")
            CSV.write(joinpath(dir, "pop.csv"), df)
            CSV.write(joinpath(dir, "memberships.csv"), table)
            sim = Simulation(configfile = cfgpath, population = joinpath(dir, "pop.csv"),
                membershipsfile = joinpath(dir, "memberships.csv"), seed = 1, infected_fraction = 0.1)
            gyms = settings(sim, DeclaredSetting{:Gym})
            @test length(gyms) == 1 && length(individuals(gyms[1])) == n - 1
            @test contact_sampling_method(gyms[1]).contactparameter == 5.0
            @test startswith(sprint(show, gyms[1]), "Gym(")
            # declared from its section alone, logged with the char it sets
            @test settingchar(DeclaredSetting{:Sauna}(id = 1)) == 'U'

            # measures find a member's gym, and do nothing for someone without one
            member, outsider = individuals(sim)[1], individuals(sim)[n]
            @test getsetting(member, sim, DeclaredSetting{:Gym}) === gyms[1]
            @test_throws ArgumentError getsetting(outsider, sim, DeclaredSetting{:Gym})
            eq = GEMS.event_queue(sim)
            empty!(eq)
            fu = SStrategy("gym_followup", sim)
            add_measure!(fu, CloseSetting())
            @test process_measure(sim, outsider, FindSetting(DeclaredSetting{:Gym}, fu)) === nothing
            @test process_measure(sim, outsider, FindSettingMembers(DeclaredSetting{:Gym}, IStrategy("gym_members", sim))) === nothing
            # nobody here works, so finding an office does nothing either
            @test process_measure(sim, member, FindSetting(Office, fu)) === nothing
            @test isempty(eq)
            process_measure(sim, member, FindSetting(DeclaredSetting{:Gym}, fu))
            @test !isempty(eq)
            empty!(eq)

            # calibration addresses a declared type by its name
            GEMS.assign_values_to_parameters!(sim; x = [2.5], arg = ["Gym"])
            @test contact_sampling_method(gyms[1]).contactparameter == 2.5
            GEMS.assign_values_to_parameters!(sim; x = [5.0], arg = ["Gym"])

            run!(sim)
            types = dataframe(infectionlogger(sim)).setting_type
            @test 'G' in types
            @test all(t -> t in ('G', '?'), types)
            @test "Gym" in GEMS._settingdata(GEMS.PostProcessor(sim)).setting_type

            # results carry a contact matrix for it, which plots after import by name alone
            rd = ResultData(sim)
            m = aggregated_setting_age_contacts(rd, DeclaredSetting{:Gym})
            @test m isa ContactMatrix && sum(m.data) > 0
            exportJLD(rd, dir)
            imported = import_resultdata(joinpath(dir, "resultdata.jld2"))
            @test aggregated_setting_age_contacts(imported, "Gym").data == m.data
            @test gemsplot(imported, type = :AggregatedSettingAgeContacts) isa Plots.Plot

            # saving and loading again rebuilds the gym
            GEMS.save(population(sim), joinpath(dir, "pop2.csv"); membershipsfile = joinpath(dir, "m2.csv"))
            again = Simulation(configfile = cfgpath, population = joinpath(dir, "pop2.csv"),
                membershipsfile = joinpath(dir, "m2.csv"), seed = 1)
            @test length(individuals(settings(again, DeclaredSetting{:Gym})[1])) == n - 1
        end

        # declaring is idempotent, and refuses a name another type has
        @test declare_setting_type!("Gym") === DeclaredSetting{:Gym}
        # a SettingModifier resolves declared setting types by name
        @test SettingModifier(factors = Dict("Gym" => 2.0), default_factor = 1.0).factors[DeclaredSetting{:Gym}] == 2.0
        @test_throws ArgumentError declare_setting_type!("Household")
        @test_throws ArgumentError declare_setting_type!("NeverUsedSetting")
        # a char on a section of a built-in type, and a char that is not one character, are refused
        @test_throws ArgumentError GEMS.determine_setting_types!(Dict("Settings" => Dict("Household" => Dict("char" => "Q"))))
        @test_throws ArgumentError GEMS.determine_setting_types!(Dict("Settings" => Dict("Pool" => Dict("char" => "PL"))))
    end

    @testset "Repeated setting types" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        # two entries of one type make count_ones(mask) fall short of plan_count, so
        # every lookup drops off the bit-counting fast path onto the scan
        plan_add!(store, i, PlanEntry(Household, Int32(10), Int32(1)))
        plan_add!(store, i, PlanEntry(Household, Int32(11), Int32(2)))
        plan_add!(store, i, PlanEntry(Municipality, Int32(40), Int32(1)))
        plan_add!(store, i, PlanEntry(Office, Int32(20), Int32(1)))

        @test plan_length(i) == 4
        @test count_ones(i.membership_mask) < plan_length(i)

        # the block stays sorted and the repeat groups with its own kind
        types = [setting_type_index(e) for e in plan_entries(store, i)]
        @test issorted(types)
        @test types[1] == types[2] == setting_type_index(Household)

        # a higher-indexed type resolves to its own entry rather than being misrouted
        # by a bit count the repeat has invalidated
        @test setting_id(store.entries[plan_slot(store, i, Office)]) == Int32(20)
        @test setting_id(store.entries[plan_slot(store, i, Municipality)]) == Int32(40)
        # a repeated type answers with the first of its entries
        first_hh = setting_id(store.entries[plan_slot(store, i, Household)])
        @test first_hh in (Int32(10), Int32(11))

        # removing one of a repeated type must not clear the type's bit
        kept = first_hh == Int32(10) ? Int32(11) : Int32(10)
        plan_remove!(store, i, plan_slot(store, i, Household))
        @test plan_slot(store, i, Household) != 0
        @test setting_id(store.entries[plan_slot(store, i, Household)]) == kept
        @test i.membership_mask & GEMS._membership_bit(setting_type_index(Household)) != 0

        # with the repeat gone the fast path comes back, and it is only correct over a
        # block the scan-path inserts left sorted
        @test count_ones(i.membership_mask) == plan_length(i)
        @test issorted([setting_type_index(e) for e in plan_entries(store, i)])
        for (T, sid) in ((Household, kept), (Office, Int32(20)), (Municipality, Int32(40)))
            @test setting_id(store.entries[plan_slot(store, i, T)]) == sid
        end

        # the last entry of the type clears the bit
        plan_remove!(store, i, plan_slot(store, i, Household))
        @test plan_slot(store, i, Household) == 0
        @test i.membership_mask & GEMS._membership_bit(setting_type_index(Household)) == 0
    end

    @testset "Active flags survive a repeated type" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        plan_add!(store, i, PlanEntry(Household, Int32(10), Int32(1)))
        plan_add!(store, i, PlanEntry(Household, Int32(11), Int32(2)))

        entry_active!(store, i, Int(i.plan_offset), false)
        # an insert relocates the block, so the cleared flag has to travel with its entry
        plan_add!(store, i, PlanEntry(Office, Int32(20), Int32(1)))
        flags = [entry_active(store, k) for k in plan_slots(store, i)]
        @test count(!, flags) == 1
        @test length(store.active) == length(store.entries)
    end

    @testset "Inactive entries count as scaled" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        plan_add!(store, i, PlanEntry(Household, Int32(1), Int32(1)))
        plan_add!(store, i, PlanEntry(Office, Int32(2), Int32(1)))
        @test !i.plan_scaled

        # an inactive entry has scale 0, so the unscaled fast path no longer applies
        entry_active!(store, i, plan_slot(store, i, Office), false)
        @test i.plan_scaled
        # removing it leaves only the unscaled household
        plan_remove!(store, i, plan_slot(store, i, Office))
        @test !i.plan_scaled

        # a slot outside the individual's block is refused
        j = Individual(id = 2, sex = 0, age = 30)
        plan_add!(store, j, PlanEntry(Household, Int32(3), Int32(1)))
        @test_throws ArgumentError entry_active!(store, i, plan_slot(store, j, Household), false)
    end

    @testset "set_active!" begin
        # a holds two offices, the second scaled; c holds none
        df = DataFrame(id = Int32[1, 2, 3], sex = Int8[0, 0, 0], age = Int8[31, 32, 33],
                       household = Int32[1, 2, 3], office = Int32[1, 2, -1])
        pop = Population(df)
        assign_settings!(pop, individuals(pop)[1], Office => 2; scale = 2.5)
        sim = Simulation(population = pop, infected_fraction = 0.0)
        plans = activity_plans(sim)
        cntnr = GEMS.settingscontainer(sim)
        a, b, c = individuals(sim)
        k1 = plan_slot(plans, a, Office, Int32(1))
        k2 = plan_slot(plans, a, Office, Int32(2))
        eff(k) = GEMS._effective_scale(plans, k)

        # one entry: off counts as 0, on restores the stored scale
        @test set_active!(sim, a, Office, 2, false) === nothing
        @test eff(k2) == 0.0f0 && eff(k1) == 1.0f0
        @test validate_plans(population(sim), cntnr)
        set_active!(sim, a, Office, 2, true)
        @test eff(k2) == 2.5f0
        set_active!(sim, b, Office, 2, false)
        @test eff(plan_slot(plans, b, Office)) == 0.0f0 && b.plan_scaled
        set_active!(sim, b, Office, 2, true)
        @test !b.plan_scaled

        # every entry of the type, and nothing else
        @test set_active!(sim, a, Office, false) === nothing
        @test eff(k1) == 0.0f0 && eff(k2) == 0.0f0
        @test eff(plan_slot(plans, a, Household)) == 1.0f0
        @test validate_plans(population(sim), cntnr)
        set_active!(sim, a, Office, true)
        @test eff(k1) == 1.0f0 && eff(k2) == 2.5f0
        # someone without an office is left alone
        @test set_active!(sim, c, Office, false) === nothing
        @test !c.plan_scaled

        # a missing entry, and types whose settings hold no entries
        @test_throws ArgumentError set_active!(sim, c, Office, 1, false)
        @test_throws ArgumentError set_active!(sim, a, Office, 99, false)
        @test_throws ArgumentError set_active!(sim, a, School, false)
        @test_throws ArgumentError set_active!(sim, a, GlobalSetting, 1, false)

        # one-person households, so infections can only happen at the office
        n = 40
        office_df = DataFrame(id = Int32.(1:n), sex = Int8.(zeros(n)), age = Int8.(fill(30, n)),
                              household = Int32.(1:n), office = Int32.(cld.(1:n, 10)))
        p = Pathogen(id = 1, name = "TestPathogen",
            progressions = [Asymptomatic(
                exposure_to_infectiousness_onset = 0,
                infectiousness_onset_to_recovery = 7)],
            transmission_function = ConstantTransmissionRate(transmission_rate = 1.0))
        function office_run(switch_off::Bool)
            osim = Simulation(population = Population(office_df), pathogens = (p,), infected_fraction = 0.1, seed = 1)
            switch_off && foreach(ind -> set_active!(osim, ind, Office, false), individuals(osim))
            run!(osim)
            return dataframe(infectionlogger(osim)).setting_type
        end
        @test 'o' in office_run(false)
        @test !('o' in office_run(true))
    end

    @testset "Id-qualified lookup" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        plan_add!(store, i, PlanEntry(Household, Int32(10), Int32(1)))
        plan_add!(store, i, PlanEntry(Household, Int32(11), Int32(2)))
        plan_add!(store, i, PlanEntry(Office, Int32(20), Int32(1)))

        # searching the whole run, not just its first entry. add_member!/remove_member! and
        # _assign_member_indices! are built on this, and silently desynced without it
        for sid in (Int32(10), Int32(11))
            slot = plan_slot(store, i, Household, sid)
            @test slot != 0
            @test setting_id(store.entries[slot]) == sid
        end
        @test plan_slot(store, i, Household, Int32(99)) == 0
        # a neighbouring type is not swept into the run
        @test plan_slot(store, i, Office, Int32(11)) == 0
        @test setting_id(store.entries[plan_slot(store, i, Office, Int32(20))]) == Int32(20)

        # a repeat joins its own kind in insertion order, so the block stays sorted
        @test [setting_id(e) for e in plan_entries(store, i)] ==
              Int32[10, 11, 20]
    end

    @testset "plan_slots" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        plan_add!(store, i, PlanEntry(Household, Int32(10), Int32(1)))
        plan_add!(store, i, PlanEntry(Household, Int32(11), Int32(2)))
        plan_add!(store, i, PlanEntry(Office, Int32(20), Int32(1)))

        hh = plan_slots(store, i, Household)
        @test length(hh) == 2
        @test [setting_id(store.entries[s]) for s in hh] == Int32[10, 11]
        # the run stops at the type boundary
        @test [setting_id(store.entries[s]) for s in plan_slots(store, i, Office)] == Int32[20]
        # and agrees with the single-slot form
        @test first(hh) == plan_slot(store, i, Household)

        # a type the individual holds none of gives an empty range, not an error
        @test isempty(plan_slots(store, i, SchoolClass))
        @test isempty(plan_slots(store, Individual(id = 2, sex = 0, age = 30), Household))
    end

    @testset "plan_remove!" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        for (T, sid) in ((Household, 10), (SchoolClass, 30), (Office, 20), (Municipality, 40))
            plan_add!(store, i, PlanEntry(T, Int32(sid), Int32(1)))
        end

        plan_remove!(store, i, plan_slot(store, i, Office))
        @test plan_length(i) == 3
        @test plan_slot(store, i, Office) == 0
        @test i.membership_mask & GEMS._membership_bit(setting_type_index(Office)) == 0
        # the survivors are untouched and still sorted
        @test issorted([setting_type_index(e) for e in plan_entries(store, i)])
        for (T, sid) in ((Household, 10), (SchoolClass, 30), (Municipality, 40))
            @test setting_id(store.entries[plan_slot(store, i, T)]) == Int32(sid)
        end

        # removing the last entry empties the plan
        for T in (Household, SchoolClass, Municipality)
            plan_remove!(store, i, plan_slot(store, i, T))
        end
        @test plan_length(i) == 0
        @test i.membership_mask == 0
        @test isempty(plan_entries(store, i))

        # a slot outside the individual's block is rejected
        j = Individual(id = 2, sex = 0, age = 30)
        plan_add!(store, j, PlanEntry(Household, Int32(1), Int32(1)))
        @test_throws ArgumentError plan_remove!(store, j, plan_slot(store, j, Household) + 5)
    end

    @testset "Freed blocks are reused" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        plan_add!(store, i, PlanEntry(Household, Int32(1), Int32(1)))
        plan_add!(store, i, PlanEntry(Office, Int32(2), Int32(1)))
        grown = length(store)

        # shrinking back to one entry must reuse the size-1 block the second add freed
        plan_remove!(store, i, plan_slot(store, i, Office))
        @test length(store) == grown

        # and growing again reuses the size-2 block that remove freed
        plan_add!(store, i, PlanEntry(Office, Int32(2), Int32(1)))
        @test length(store) == grown
    end

    @testset "Active flags" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        plan_add!(store, i, PlanEntry(Household, Int32(1), Int32(1)))
        plan_add!(store, i, PlanEntry(Office, Int32(2), Int32(1)))

        @test length(store.active) == length(store.entries)
        # an entry applies until something gates it
        @test all(entry_active(store, plan_slot(store, i, T)) for T in (Household, Office))

        # a cleared flag follows its entry when the block is relocated by an add
        entry_active!(store, i, plan_slot(store, i, Household), false)
        plan_add!(store, i, PlanEntry(SchoolClass, Int32(3), Int32(1)))
        @test !entry_active(store, plan_slot(store, i, Household))
        @test entry_active(store, plan_slot(store, i, Office))
        @test entry_active(store, plan_slot(store, i, SchoolClass))

        # and when a remove relocates it
        plan_remove!(store, i, plan_slot(store, i, SchoolClass))
        @test !entry_active(store, plan_slot(store, i, Household))
        @test entry_active(store, plan_slot(store, i, Office))
        @test length(store.active) == length(store.entries)

        # build_plans! leaves every entry applying
        df = DataFrame(id = Int32.(1:3), age = Int8.(20:22), sex = Int8.(ones(3)),
                       household = Int32[1, 1, 2])
        pop = Population(df)
        plans = activity_plans(pop)
        @test length(plans.active) == length(plans.entries)
        @test all(plans.active)
    end

    @testset "plan_set_setting_id!" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        plan_add!(store, i, PlanEntry(Household, Int32(7), Int32(2)))
        slot = plan_slot(store, i, Household)
        plan_set_setting_id!(store, slot, Int32(3))
        @test setting_id(store.entries[slot]) == Int32(3)
        # the member index survives a renumbering
        @test member_index(store.entries[slot]) == Int32(2)
    end

    @testset "build_plans!" begin
        df = DataFrame(id = Int32.(1:3), age = Int8.(20:22), sex = Int8.(ones(3)),
                       household = Int32[1, 1, 2],
                       office = Int32[5, -1, 5],
                       municipality = Int32[9, 9, 9])
        pop = Population(df)
        plans = activity_plans(pop)
        inds = individuals(pop)

        @test membership_column(Household) == :household
        # every entry block is sorted, and DEFAULT_SETTING_ID contributes none
        for ind in inds
            @test issorted([setting_type_index(e) for e in plan_entries(plans, ind)])
        end
        @test plan_length(inds[1]) == 3
        @test plan_length(inds[2]) == 2   # no office
        @test setting_id(plans.entries[plan_slot(plans, inds[2], Household)]) == Int32(1)
        @test plan_slot(plans, inds[2], Office) == 0
        # a column the file does not carry yields no entries at all
        @test all(ind -> plan_slot(plans, ind, SchoolClass) == 0, inds)

        # member indices are not known until the settings exist
        @test_throws ErrorException member_index(inds[1], Household, plans)
    end

    @testset "Population round-trip" begin
        df = DataFrame(id = Int32.(1:4), age = Int8.(20:23), sex = Int8.(ones(4)),
                       household = Int32[1, 1, 2, 2],
                       office = Int32[3, 3, -1, 4],
                       municipality = Int32[7, 7, 7, 7])
        pop = Population(df)
        back = Population(dataframe(pop))

        for T in (Household, Office, Municipality)
            before = [setting_id(i, T, activity_plans(pop)) for i in individuals(pop)]
            after = [setting_id(i, T, activity_plans(back)) for i in individuals(back)]
            @test before == after
        end
    end

    @testset "assign_member_indices! and validate_plans" begin
        sim = Simulation(pop_size = 500, seed = 1234)
        pop = population(sim)
        plans = activity_plans(pop)

        @test plans.indexed
        @test validate_plans(pop, GEMS.settingscontainer(sim))

        # every entry points back at its own individual in the named setting
        for T in (Household, Office, SchoolClass)
            for s in GEMS.settings(GEMS.settingscontainer(sim), T)
                for (k, ind) in enumerate(individuals(s))
                    @test member_index(ind, T, plans) == k
                    @test setting_id(ind, T, plans) == id(s)
                end
            end
        end

        # a corrupted index is caught
        slot = plan_slot(plans, individuals(pop)[1], Household)
        original = member_index(plans.entries[slot])
        plan_set_member_index!(plans, slot, original + 1000)
        @test_throws ErrorException validate_plans(pop, GEMS.settingscontainer(sim))
        plan_set_member_index!(plans, slot, original)
    end

    @testset "Several settings of one type" begin
        df = DataFrame(id = Int32.(1:4), age = Int8.(30:33), sex = Int8.(ones(4)),
                       household = Int32[1, 1, 2, 2],
                       office = Int32[1, 1, 2, 2])
        pop = Population(df)
        a, b = individuals(pop)[1], individuals(pop)[2]
        # a also works in the office of household 2, b in an office nobody else names
        assign_settings!(pop, a, Office => 2)
        assign_settings!(pop, b, Office => 3)
        sim = Simulation(population = pop)
        cntnr = GEMS.settingscontainer(sim)
        plans = activity_plans(pop)
        offices = GEMS.settings(cntnr, Office)

        # every entry reached a member list, including a setting only a second entry names
        @test validate_plans(pop, cntnr)
        @test length(offices) == 3
        @test a in individuals(offices[1]) && a in individuals(offices[2])
        @test individuals(offices[3]) == [b]
        # the first entry of the type is the primary
        @test setting_id(a, Office, plans) == Int32(1)

        # spreading from a reaches every office the plan names, the second one included
        reached = Int32[]
        GEMS._foreach_spread_setting(a, sim, GEMS._draw_at_visit) do setting, pos, drawn
            setting isa Office && push!(reached, id(setting))
        end
        @test reached == Int32[1, 2]

        # once the settings exist, an entry needs its setting edited too
        @test_throws ArgumentError assign_settings!(pop, a, Office => 3)
    end

    @testset "The same setting twice is refused" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        plan_add!(store, i, PlanEntry(Office, Int32(5), Int32(1)))
        @test_throws ArgumentError plan_add!(store, i, PlanEntry(Office, Int32(5), Int32(2)))
        @test plan_length(i) == 1
        # the same id under another type is another setting
        plan_add!(store, i, PlanEntry(Household, Int32(5), Int32(1)))
        @test plan_length(i) == 2
    end

    @testset "Primary entries" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        # a household first, so the office run does not start at the block start
        plan_add!(store, i, PlanEntry(Household, Int32(10), Int32(1)))
        plan_add!(store, i, PlanEntry(Office, Int32(20), Int32(1)))
        plan_add!(store, i, PlanEntry(Office, Int32(21), Int32(2)))

        # a repeat joins behind the primary, unless it is added as the primary
        @test setting_id(i, Office, store) == Int32(20)
        plan_add!(store, i, PlanEntry(Office, Int32(22), Int32(3)); primary = true)
        @test setting_ids(i, Office, store) == Int32[22, 20, 21]

        # set_primary! moves an entry to the front, its active bit and member index with it
        entry_active!(store, i, plan_slot(store, i, Office, Int32(21)), false)
        set_primary!(store, i, Office, 21)
        @test setting_ids(i, Office, store) == Int32[21, 22, 20]
        @test !entry_active(store, plan_slot(store, i, Office))
        @test member_index(store.entries[plan_slot(store, i, Office)]) == Int32(2)
        @test issorted([setting_type_index(e) for e in plan_entries(store, i)])
        @test setting_id(i, Household, store) == Int32(10)
        @test_throws ArgumentError set_primary!(store, i, Office, 99)

        # removing the primary promotes the next
        plan_remove!(store, i, plan_slot(store, i, Office))
        @test setting_id(i, Office, store) == Int32(22)
    end

    @testset "Primary through the population" begin
        df = DataFrame(id = Int32.(1:3), age = Int8.(30:32), sex = Int8.(ones(3)),
                       household = Int32[1, 2, 2])
        pop = Population(df)
        a, b = individuals(pop)[1], individuals(pop)[2]
        plans = activity_plans(pop)
        # a also lives in household 2 and makes it their primary
        assign_settings!(pop, a, Household => 2; primary = true)
        @test household_id(a, plans) == Int32(2)
        @test setting_ids(a, Household, plans) == Int32[2, 1]

        sim = Simulation(population = pop)
        @test validate_plans(pop, GEMS.settingscontainer(sim))
        # once built, add_member! and set_primary! do the same through the settings
        add_member!(households(sim)[1], b, sim; primary = true)
        @test household_id(b, plans) == Int32(1)
        set_primary!(sim, b, Household, 2)
        @test setting_ids(b, Household, plans) == Int32[2, 1]
        @test validate_plans(pop, GEMS.settingscontainer(sim))
    end

    @testset "Membership table" begin
        df = DataFrame(id = Int32.(1:3), age = Int8.(30:32), sex = Int8.(ones(3)),
                       household = Int32[1, 1, 2],
                       office = Int32[5, -1, 6])
        table = DataFrame(id = Int32[1, 1, 2, 2],
                          setting_type = ["Office", "Household", "Office", "Office"],
                          setting_id = Int32[7, 2, 8, 9],
                          primary = [false, false, false, true])
        pop = Population(df; memberships = table)
        plans = activity_plans(pop)
        a, b, c = individuals(pop)

        # the population row holds the primary, and the table's rows follow it in file order
        @test setting_ids(a, Office, plans) == Int32[5, 7]
        @test setting_ids(a, Household, plans) == Int32[1, 2]
        # with no office in its row, b's primary is the row that says so
        @test setting_ids(b, Office, plans) == Int32[9, 8]
        @test setting_ids(c, Office, plans) == Int32[6]
        for ind in (a, b, c)
            @test issorted([setting_type_index(e) for e in plan_entries(plans, ind)])
        end
        @test all(plans.active)
        @test a.membership_mask == GEMS._membership_bit(setting_type_index(Household)) |
                                   GEMS._membership_bit(setting_type_index(Office))

        # both tables together rebuild the same plans
        @test nrow(memberships(pop)) == 3
        @test nrow(memberships(Population(df))) == 0
        back = Population(dataframe(pop); memberships = memberships(pop))
        for T in (Household, Office)
            @test [setting_ids(i, T, activity_plans(back)) for i in individuals(back)] ==
                  [setting_ids(i, T, plans) for i in individuals(pop)]
        end

        # and the settings they name get built
        sim = Simulation(population = pop)
        @test validate_plans(pop, GEMS.settingscontainer(sim))
    end

    @testset "Membership table errors" begin
        df = DataFrame(id = Int32.(1:2), age = Int8.(30:31), sex = Int8.(ones(2)),
                       household = Int32[1, 2], office = Int32[5, -1])
        rows(ids, types, sids; kw...) =
            DataFrame(; id = Int32.(ids), setting_type = types, setting_id = Int32.(sids), kw...)

        # an individual the population does not hold
        @test_throws ArgumentError Population(df; memberships = rows([3], ["Office"], [7]))
        # a type nobody registered, and one the tables do not carry yet
        @test_throws ArgumentError Population(df; memberships = rows([1], ["Bakery"], [7]))
        @test_throws ArgumentError Population(df; memberships = rows([1], ["Department"], [7]))
        # ids start at 1
        @test_throws ArgumentError Population(df; memberships = rows([1], ["Office"], [0]))
        # the same setting twice, against the population row or within the table
        @test_throws ArgumentError Population(df; memberships = rows([1], ["Office"], [5]))
        @test_throws ArgumentError Population(df; memberships = rows([2, 2], ["Office", "Office"], [7, 7]))
        # a primary where the population row already names one, and two primaries
        @test_throws ArgumentError Population(df; memberships = rows([1], ["Office"], [7]; primary = [true]))
        @test_throws ArgumentError Population(df;
            memberships = rows([2, 2], ["Office", "Office"], [7, 8]; primary = [true, true]))
        # a missing column
        @test_throws ArgumentError Population(df; memberships = DataFrame(id = Int32[1], setting_id = Int32[7]))
    end

    @testset "Membership table through the pool" begin
        # the file path a real second membership takes: table -> plans -> settings -> pool.
        # `repeats` is counted when the pool is built and never recounted, so it has to be
        # right here or the department's frame silently holds the member twice.
        df = DataFrame(id = Int32[1, 2, 3], sex = Int8[0, 0, 0], age = Int8[30, 31, 32],
                       household = Int32[1, 1, 1], office = Int32[1, 2, 2])
        mktempdir() do dir
            path = joinpath(dir, "pop.csv")
            mpath = joinpath(dir, "extra.csv")
            spath = joinpath(dir, "settings.jld2")
            CSV.write(path, df)
            CSV.write(mpath, DataFrame(id = Int32[1], setting_type = ["Office"], setting_id = Int32[2]))
            # both offices in one department, so the repeat lands inside one block
            jldsave(spath; data = Dict(
                :Office => DataFrame(id = Int32[1, 2], contained = Int32[1, 1]),
                :Department => DataFrame(id = Int32[1], contains = [Int32[1, 2]])))

            sim = Simulation(population = path, membershipsfile = mpath, settingsfile = spath)
            cntnr = GEMS.settingscontainer(sim)
            ind = individuals(sim)[1]

            @test setting_ids(ind, Office, GEMS.activity_plans(sim)) == Int32[1, 2]
            @test cntnr.pools[Office].repeats == 1

            # the department spans both offices; the second copy is dropped from its frame
            dept = settings(sim, Department)[1]
            @test count(m -> m === ind, living_members(dept, cntnr)) == 1
            @test length(living_members(dept, cntnr)) == 3
            # and measures, which read the members through the simulation, see them once too
            @test count(m -> m === ind, individuals(dept, sim)) == 1

            @test validate_plans(population(sim), cntnr)
            step!(sim)
        end
    end

    @testset "Membership table survives the ind_extension rebuild" begin
        df = DataFrame(id = Int32.(1:3), age = Int8.(30:32), sex = Int8.(ones(3)),
                       household = Int32[1, 1, 2])
        extra = DataFrame(id = Int32[1], setting_type = ["Household"], setting_id = Int32[2])
        pop = Population(df; memberships = extra)
        # an extension on a ready population goes through a rebuild of it
        sim = Simulation(population = pop,
            ind_extension = DataFrame(id = Int32.(1:3), score = Float32[1, 2, 3]))
        a = individuals(population(sim))[1]
        @test setting_ids(a, Household, sim) == Int32[1, 2]
        @test a.score == 1.0f0
    end

    @testset "container_frame_index" begin
        cntnr = SettingsContainer()
        add_types!(cntnr, [SchoolClass, SchoolYear])
        inds = [Individual(id = Int32(j), age = 10, sex = 1) for j in 1:9]
        cs = [SchoolClass(id = Int32(1), individuals = inds[1:3], contained = Int32(1)),
              SchoolClass(id = Int32(2), individuals = inds[4:6], contained = Int32(1)),
              SchoolClass(id = Int32(3), individuals = inds[7:9], contained = Int32(1))]
        sy = SchoolYear(id = Int32(1), contains = Int32[1, 2, 3])
        for x in vcat(cs, [sy]); GEMS.add!(cntnr, x); end
        GEMS.build_pools!(cntnr)

        # the derived index must agree with the member's actual position in the frame, closed classes included
        function check_all()
            frame = GEMS.living_members(sy, cntnr)
            for c in cs, (k, ind) in enumerate(individuals(c))
                idx = container_frame_index(cntnr, sy, c, k)
                @test idx != GEMS.DEFAULT_MEMBER_INDEX
                @test frame[idx] === ind
            end
        end

        # nothing closed: one unbroken span
        check_all()
        # closed classes stay in the year's frame, which needs no repack for it
        close!(cs[1])
        check_all()
        open!(cs[1]); close!(cs[2])
        check_all()
        open!(cs[2])

        # a closed container holds nobody
        close!(sy); GEMS.repack_dirty_pools!(cntnr)
        @test container_frame_index(cntnr, sy, cs[1], 1) == GEMS.DEFAULT_MEMBER_INDEX
        open!(sy)
    end

    @testset "container_frame_index with a repeat" begin
        cntnr = SettingsContainer()
        add_types!(cntnr, [SchoolClass, SchoolYear])
        inds = [Individual(id = Int32(j), age = 10, sex = 1) for j in 1:9]
        cs = [SchoolClass(id = Int32(1), individuals = inds[1:3], contained = Int32(1)),
              SchoolClass(id = Int32(2), individuals = inds[4:6], contained = Int32(1)),
              SchoolClass(id = Int32(3), individuals = inds[7:9], contained = Int32(1))]
        sy = SchoolYear(id = Int32(1), contains = Int32[1, 2, 3])
        for x in vcat(cs, [sy]); GEMS.add!(cntnr, x); end
        GEMS.build_pools!(cntnr)
        pop = Population(inds)
        # every member holds an entry for its class, which is what `validate_plans` requires and
        # what `add_member!` reads to decide whether the newcomer is already in the hierarchy
        plans = GEMS.activity_plans(pop)
        for (k, ind) in enumerate(inds)
            assign_settings!(pop, ind, SchoolClass => div(k - 1, 3) + 1)
            GEMS.plan_set_member_index!(plans, Int(ind.plan_offset), mod(k - 1, 3) + 1)
        end
        plans.indexed = true

        # inds[4] now sits in cs[1] and cs[2], so the year holds one of the two copies
        add_member!(cs[1], inds[4], pop)
        GEMS.repack_dirty_pools!(cntnr)
        frame = GEMS.living_members(sy, cntnr)

        kept = container_frame_index(cntnr, sy, cs[1], 4)
        @test kept != GEMS.DEFAULT_MEMBER_INDEX
        @test frame[kept] === inds[4]
        # the dropped copy has no position, which is what gives it one turn and not two
        @test container_frame_index(cntnr, sy, cs[2], 1) == GEMS.DEFAULT_MEMBER_INDEX

        # closing the class the kept copy is in moves nothing, and the member still attends the year
        # through the other class, while someone only in the closed class does not
        close!(cs[1])
        @test container_frame_index(cntnr, sy, cs[1], 4) == kept
        @test container_frame_index(cntnr, sy, cs[2], 1) == GEMS.DEFAULT_MEMBER_INDEX
        @test GEMS._membership_scale(plans, inds[4], sy, cntnr) == 1.0f0
        @test GEMS._membership_scale(plans, inds[1], sy, cntnr) == 0.0f0
        open!(cs[1])
    end

    @testset "Gate: a second office transmits" begin
        # two individuals who share nothing but the infecter's second office
        df = DataFrame(id = Int32[1, 2], sex = Int8[0, 0], age = Int8[31, 32],
                       household = Int32[1, 2], office = Int32[1, 2])
        # infectious from tick 1, and every contact infects
        p = Pathogen(id = 1, name = "TestPathogen",
            progressions = [Asymptomatic(
                exposure_to_infectiousness_onset = 0,
                infectiousness_onset_to_recovery = 7)],
            transmission_function = ConstantTransmissionRate(transmission_rate = 1.0))

        function gate_run(second_office::Bool)
            pop = Population(df)
            second_office && assign_settings!(pop, individuals(pop)[1], Office => 2)
            # one contact per infectious member, which in a two-person office is the other one
            sim = Simulation(population = pop, pathogens = (p,), infected_fraction = 0.0,
                office_contacts = RandomSampling())
            # the flush commits the infection, so the next sweep finds the infecter infectious
            infect!(individuals(sim)[1], sim)
            GEMS.flush_pending_infections!(sim)
            step!(sim)
            step!(sim)
            return sim
        end

        sim = gate_run(true)
        @test validate_plans(population(sim), GEMS.settingscontainer(sim))
        caught = filter(r -> r.id_b == 2, infections(sim))
        @test nrow(caught) == 1
        @test caught.id_a[1] == 1
        @test caught.tick[1] == 1
        @test caught.setting_type[1] == 'o'
        @test caught.setting_id[1] == 2

        # without the second office there is no path between them
        sim = gate_run(false)
        @test !infected(individuals(sim)[2])
        @test nrow(filter(r -> r.id_b == 2, infections(sim))) == 0
    end

    @testset "Scale flag follows the entries" begin
        store = ActivityPlanStore()
        i = Individual(id = 1, sex = 0, age = 30)
        plan_add!(store, i, PlanEntry(Household, Int32(10), Int32(1)))
        @test !i.plan_scaled
        plan_add!(store, i, PlanEntry(Household, Int32(11), Int32(2), 0.5))
        @test i.plan_scaled
        set_scale!(store, i, Household, 11, 1.0)
        @test !i.plan_scaled
        set_scale!(store, i, Household, 10, 3.0)
        @test i.plan_scaled
        @test_throws ArgumentError set_scale!(store, i, Household, 99, 0.5)

        # removing the only scaled entry clears the flag
        plan_remove!(store, i, plan_slot(store, i, Household, Int32(10)))
        @test !i.plan_scaled
        # derived, so a population file cannot set it
        @test !(:plan_scaled in GEMS.individual_base_fieldnames())
        # once the settings are built, only the simulation may change a scale
        store.indexed = true
        @test_throws ArgumentError set_scale!(store, i, Household, 11, 2.0)
    end

    @testset "Membership table scales" begin
        df = DataFrame(id = Int32.(1:2), age = Int8.(30:31), sex = Int8.(ones(2)),
                       household = Int32[1, 2], office = Int32[5, -1])
        rows(ids, types, sids, scales) = DataFrame(id = Int32.(ids), setting_type = types,
            setting_id = Int32.(sids), scale = scales)

        # a row naming the population row's own setting only scales it; the others are new entries
        pop = Population(df; memberships = rows([1, 1, 1], ["Household", "Household", "Office"], [1, 2, 7], [0.5, 0.5, 2.5]))
        plans = activity_plans(pop)
        a, b = individuals(pop)
        @test setting_ids(a, Household, plans) == Int32[1, 2]
        @test [entry_scale(plans.entries[k]) for k in plan_slots(plans, a, Household)] == Float16[0.5, 0.5]
        @test [entry_scale(plans.entries[k]) for k in plan_slots(plans, a, Office)] == Float16[1.0, 2.5]
        @test a.plan_scaled && !b.plan_scaled

        # both tables together rebuild the same plans, the primary's scale included
        back = Population(dataframe(pop); memberships = memberships(pop))
        @test [entry_scale(e) for e in plan_entries(activity_plans(back), individuals(back)[1])] ==
              [entry_scale(e) for e in plan_entries(plans, a)]

        # out of range, and one entry scaled twice
        @test_throws ArgumentError Population(df; memberships = rows([1], ["Office"], [7], [-0.5]))
        @test_throws ArgumentError Population(df; memberships = rows([1], ["Office"], [7], [70000.0]))
        @test_throws ArgumentError Population(df; memberships = rows([1], ["Office"], [7], [NaN]))
        @test_throws ArgumentError Population(df;
            memberships = rows([1, 1], ["Office", "Office"], [5, 5], [0.5, 0.5]))

        # once the settings exist, each carries a bound on its members' scales
        sim = Simulation(population = pop)
        @test validate_plans(pop, GEMS.settingscontainer(sim))
        k = last(plan_slots(plans, a, Office))
        sid = setting_id(plans.entries[k])
        @test GEMS._scale_bound(settings(sim, Office)[sid]) == 2.5f0
        # and the simulation changes scales together with the bound
        @test_throws ArgumentError set_scale!(pop, a, Office, sid, 1.0)
        set_scale!(sim, a, Office, sid, 1.0)
        @test GEMS._scale_bound(settings(sim, Office)[sid]) == 1.0f0
        set_scale!(sim, a, Office, sid, 4.0)
        @test GEMS._scale_bound(settings(sim, Office)[sid]) == 4.0f0
        @test validate_plans(pop, GEMS.settingscontainer(sim))

        # Float16 stores 2.3 as 2.3007812, so a raised bound has to cover that, not 2.3
        set_scale!(sim, a, Office, sid, 1.0)
        set_scale!(sim, a, Office, sid, 2.3)
        @test validate_plans(pop, GEMS.settingscontainer(sim))
        set_scale!(sim, a, Office, sid, 1.0)
        add_member!(settings(sim, Office)[sid], b, sim; scale = 2.3)
        @test validate_plans(pop, GEMS.settingscontainer(sim))

        # an inactive entry keeps its scale and its setting's bound, so the plans still validate
        entry_active!(plans, b, plan_slot(plans, b, Office, sid), false)
        @test b.plan_scaled
        @test validate_plans(pop, GEMS.settingscontainer(sim))
    end

    @testset "Membership scales" begin
        cntnr = SettingsContainer()
        add_types!(cntnr, [SchoolClass, SchoolYear, School])
        inds = [Individual(id = Int32(j), age = 10, sex = 1) for j in 1:11]
        x, y, z, w, v = inds[7], inds[8], inds[9], inds[10], inds[11]
        # school 1: year 1 holds classes 1 and 2, year 2 holds class 3. school 2: year 3 holds class 4
        cs = [SchoolClass(id = Int32(1), individuals = [inds[1], inds[2], x, y, v], contained = Int32(1)),
              SchoolClass(id = Int32(2), individuals = [inds[3], x, v], contained = Int32(1)),
              SchoolClass(id = Int32(3), individuals = [inds[4], y, z], contained = Int32(2)),
              SchoolClass(id = Int32(4), individuals = [inds[5], inds[6], z, w], contained = Int32(3))]
        ys = [SchoolYear(id = Int32(1), contains = Int32[1, 2], contained = Int32(1)),
              SchoolYear(id = Int32(2), contains = Int32[3], contained = Int32(1)),
              SchoolYear(id = Int32(3), contains = Int32[4], contained = Int32(2))]
        ss = [School(id = Int32(1), contains = Int32[1, 2]), School(id = Int32(2), contains = Int32[3])]
        for s in vcat(cs, ys, ss); GEMS.add!(cntnr, s); end
        GEMS.build_pools!(cntnr)

        pop = Population(inds)
        for (k, c) in enumerate(cs), m in individuals(c)
            m in (x, y, z, w, v) || assign_settings!(pop, m, SchoolClass => k)
        end
        for (ind, cid, s) in ((x, 1, 0.5), (x, 2, 0.5), (y, 1, 0.7), (y, 3, 0.7), (z, 3, 0.3), (z, 4, 0.4),
                              (w, 4, 0.25), (v, 1, 2.0), (v, 2, 0.5))
            assign_settings!(pop, ind, SchoolClass => cid; scale = s)
        end
        plans = activity_plans(pop)
        ms(ind, s) = GEMS._membership_scale(plans, ind, s, cntnr)

        # a leaf reads its own entry, and the global setting has none
        @test ms(x, cs[1]) == 0.5f0
        @test ms(inds[1], cs[1]) == 1.0f0
        @test GEMS._membership_scale(plans, x, GlobalSetting(contact_sampling_method = RandomSampling()), cntnr) == 1.0f0
        # a lone leaf entry is taken as it is
        @test ms(inds[1], ys[1]) == 1.0f0
        @test ms(w, ss[2]) == 0.25f0
        # leaves under one container add up, capped at the larger of 1 and the largest
        @test ms(x, ys[1]) == 1.0f0
        @test isapprox(ms(y, ys[1]), 0.7; atol = 1e-3)
        @test ms(y, ss[1]) == 1.0f0
        @test ms(v, ys[1]) == 2.0f0
        @test ms(v, ss[1]) == 2.0f0
        # a leaf under another container does not count
        @test isapprox(ms(z, ss[1]), 0.3; atol = 1e-3)
        @test isapprox(ms(z, ss[2]), 0.4; atol = 1e-3)

        # closed leaves, and leaves below a closed container, drop out
        close!(cs[2])
        @test ms(x, ys[1]) == 0.5f0
        open!(cs[2])
        close!(ys[2])
        @test isapprox(ms(y, ss[1]), 0.7; atol = 1e-3)
        @test ms(z, ss[1]) == 0.0f0
        open!(ys[2])

        # an inactive entry counts as scale 0, at its leaf and in every container above it
        x1 = plan_slot(plans, x, SchoolClass, Int32(1))
        x2 = plan_slot(plans, x, SchoolClass, Int32(2))
        entry_active!(plans, x, x1, false)
        @test ms(x, cs[1]) == 0.0f0
        @test ms(x, cs[2]) == 0.5f0
        @test ms(x, ys[1]) == 0.5f0
        # with every leaf below inactive, the container gives 0 too
        entry_active!(plans, x, x2, false)
        @test ms(x, ys[1]) == 0.0f0
        @test ms(x, ss[1]) == 0.0f0
        # a lone leaf entry is taken as it is, inactive included
        w4 = plan_slot(plans, w, SchoolClass, Int32(4))
        entry_active!(plans, w, w4, false)
        @test ms(w, ss[2]) == 0.0f0
        # an unscaled member switched off leaves the fast path, and returns to it when switched on
        i1 = inds[1]
        @test !i1.plan_scaled
        entry_active!(plans, i1, plan_slot(plans, i1, SchoolClass), false)
        @test i1.plan_scaled
        @test ms(i1, cs[1]) == 0.0f0
        @test ms(i1, ys[1]) == 0.0f0
        entry_active!(plans, i1, plan_slot(plans, i1, SchoolClass), true)
        @test !i1.plan_scaled
        @test ms(i1, cs[1]) == 1.0f0
        # everything applies again for what follows
        entry_active!(plans, x, x1, true)
        entry_active!(plans, x, x2, true)
        entry_active!(plans, w, w4, true)

        # the leaf range agrees with climbing `contained`, for every leaf and container
        function ancestor(s, C)
            while !(s isa C)
                s = GEMS.settings(cntnr, GEMS.contained_type(typeof(s)))[s.contained]
            end
            return s
        end
        for c in cs, C in (SchoolYear, School), p in GEMS.settings(cntnr, C)
            @test (c.pool_leaf in GEMS._leaf_range(p)) == (ancestor(c, C) === p)
        end

        # once indexed, a leaf above 1 bounds itself and every container above it
        assign_member_indices!(pop, cntnr)
        @test GEMS._scale_bound(cs[1]) == 2.0f0
        @test GEMS._scale_bound(ys[1]) == 2.0f0
        @test GEMS._scale_bound(ss[1]) == 2.0f0
        @test GEMS._scale_bound(cs[3]) == 1.0f0
        @test GEMS._scale_bound(ss[2]) == 1.0f0
        # a member edit moves its leaf's bound at once, and the containers' at the next repack
        add_member!(cs[4], inds[1], pop; scale = 3.0)
        @test GEMS._scale_bound(cs[4]) == 3.0f0
        GEMS.repack_dirty_pools!(cntnr)
        @test GEMS._scale_bound(ys[3]) == 3.0f0
        @test GEMS._scale_bound(ss[2]) == 3.0f0
        remove_member!(cs[4], inds[1], pop)
        GEMS.repack_dirty_pools!(cntnr)
        @test GEMS._scale_bound(cs[4]) == 1.0f0
        @test GEMS._scale_bound(ss[2]) == 1.0f0
    end

    @testset "Scaled contact sampling" begin
        cntnr = SettingsContainer()
        plans = ActivityPlanStore()
        csm = ContactparameterSampling(20.0)
        hh = Household(id = Int32(1), contact_sampling_method = csm,
                       individuals = [Individual(id = Int32(j), age = 30, sex = 1) for j in 1:10])
        present = GEMS.living_members(hh, cntnr)
        draws = Individual[]
        sampled(s, p, rng, s_host, bound; replace = true, oversample = 1) = GEMS.sample_scaled_contacts!(Individual[], draws,
            with_replace(contact_sampling_method(s), replace, oversample), s, 1, p, Int16(1), rng, plans, cntnr,
            Float32(s_host), Float32(bound))

        # unscaled, it is the plain draw with no extra randomness
        r1 = Xoshiro(7); r2 = copy(r1)
        plain = Individual[]
        sample_contacts!(plain, csm, hh, 1, present, Int16(1), r1)
        @test sampled(hh, present, r2, 1, 1) == plain
        @test r1 == r2
        @test isempty(sampled(hh, present, Xoshiro(7), 0, 1))

        # the host's scale and the bound set how much is drawn; unscaled contacts are thinned against the bound
        rng = Xoshiro(11)
        n = 4000
        mean_contacts(s, p, s_host, bound) = sum(_ -> length(sampled(s, p, rng, s_host, bound)), 1:n) / n
        @test isapprox(mean_contacts(hh, present, 0.5, 1), 10.0; atol = 0.3)
        @test isapprox(mean_contacts(hh, present, 2.5, 1), 50.0; atol = 0.8)
        @test isapprox(mean_contacts(hh, present, 1, 2.5), 20.0; atol = 0.5)

        # in a pair the other member is the only candidate, so its own scale shows directly
        pair = [Individual(id = Int32(11), age = 30, sex = 1), Individual(id = Int32(12), age = 30, sex = 1)]
        hh2 = Household(id = Int32(2), contact_sampling_method = RandomSampling(), individuals = pair)
        p2 = GEMS.living_members(hh2, cntnr)
        plan_add!(plans, pair[2], PlanEntry(Household, Int32(2), Int32(2), 0.5))
        @test isapprox(mean_contacts(hh2, p2, 1, 1), 0.5; atol = 0.03)
        @test isapprox(mean_contacts(hh2, p2, 0.5, 1), 0.25; atol = 0.03)
        set_scale!(plans, pair[2], Household, 2, 2.5)
        @test isapprox(mean_contacts(hh2, p2, 1, 2.5), 2.5; atol = 0.08)

        # without replacement several draws merge: nobody twice, and a pair at scale <= 1 meets at its scaled rate
        hh4 = Household(id = Int32(4), contact_sampling_method = ContactparameterSampling(3.0),
                        individuals = [Individual(id = Int32(20 + j), age = 30, sex = 1) for j in 1:10])
        p4 = GEMS.living_members(hh4, cntnr)
        target = p4[2]
        plan_add!(plans, target, PlanEntry(Household, Int32(4), Int32(2), 0.5))
        hits = 0
        repeats = 0
        for _ in 1:n
            cs = sampled(hh4, p4, rng, 1.5, 1.5; replace = false)
            repeats += !allunique(cs)
            hits += target in cs
        end
        @test repeats == 0
        # one call meets a given member with probability 3/9; 1.5 * 0.5 of that
        @test isapprox(hits / n, 0.75 * 3 / 9; atol = 0.02)

        # a pair above 1 caps when drawn repeatedly, and oversampling shrinks that bias
        hh5 = Household(id = Int32(5), contact_sampling_method = RandomSampling(),
                        individuals = [Individual(id = Int32(40 + j), age = 30, sex = 1) for j in 1:4])
        p5 = GEMS.living_members(hh5, cntnr)
        plan_add!(plans, p5[2], PlanEntry(Household, Int32(5), Int32(2), 1.2))
        meets(oversample) = count(_ -> p5[2] in sampled(hh5, p5, rng, 2, 2; replace = false, oversample = oversample), 1:n) / n
        # four calls draw it m ~ Binomial(4, 1/3) times, each worth 0.6 and capped at 1
        @test isapprox(meets(1), (0.6 * 32 + 33) / 81; atol = 0.025)
        @test isapprox(meets(50), 2 * 1.2 / 3; atol = 0.025)

        # a lone member could only meet itself, so no sampler is asked, not even one that would throw
        alone = Individual(id = Int32(13), age = 30, sex = 1)
        hh3 = Household(id = Int32(3), contact_sampling_method = RandomSampling(), individuals = [alone])
        p3 = GEMS.living_members(hh3, cntnr)
        @test_throws ArgumentError sample_contacts!(Individual[], RandomSampling(), hh3, 1, p3, Int16(1), Xoshiro(1))
        r3 = Xoshiro(5); r3_before = copy(r3)
        @test isempty(sampled(hh3, p3, r3, 1, 1))
        @test r3 == r3_before
    end

    @testset "Thinned contact sampling" begin
        # two scaled classes in one year, with members 5 and 6 in both and member 3 at scale 0
        cntnr = SettingsContainer()
        add_types!(cntnr, [SchoolClass, SchoolYear])
        inds = [Individual(id = Int32(j), age = 30, sex = 1) for j in 1:10]
        cs = [SchoolClass(id = Int32(1), individuals = inds[1:6], contained = Int32(1)),
              SchoolClass(id = Int32(2), individuals = inds[5:10], contained = Int32(1))]
        yr = SchoolYear(id = Int32(1), contains = Int32[1, 2])
        for s in vcat(cs, [yr]); GEMS.add!(cntnr, s); end
        GEMS.build_pools!(cntnr)
        pop = Population(inds)
        for (k, c) in enumerate(cs), m in individuals(c)
            assign_settings!(pop, m, SchoolClass => k; scale = id(m) == 3 ? 0.0 : 0.25 * id(m))
        end
        assign_member_indices!(pop, cntnr)
        plans = activity_plans(pop)

        # the scale keep, and the unique keep with thin = 1 against `bound / w`, decide and draw exactly as the unthinned keep
        function unthinned_keep(c, f, bound, s, rng)
            p = f * GEMS._membership_scale(plans, c, s, cntnr) / bound
            return p >= 1 || gems_rand(rng) < p
        end
        r1 = Xoshiro(3); r2 = copy(r1)
        same = true
        for s in (cs[1], cs[2], yr), c in GEMS.living_members(s, cntnr), _ in 1:20
            sc = GEMS._membership_scale(plans, c, s, cntnr)
            # the setting's bound, and a bound equal to the contact's own scale
            for bound in unique((GEMS._scale_bound(s), sc))
                bound > 0 || continue
                same &= GEMS._keep_contact(c, bound, plans, s, cntnr, r1) == unthinned_keep(c, 1.0f0, bound, s, r2)
                for w in Float32[0.2, 1, 1.5, 3]
                    same &= GEMS._keep_unique_contact(c, w, 1.0f0, bound, plans, s, cntnr, r1, false) ==
                        unthinned_keep(c, 1.0f0, bound / w, s, r2)
                end
            end
        end
        @test same
        @test r1 == r2

        # the sampler thins before drawing, so a contact's scale is read only for the draws thinning keeps:
        # once to see whether it is present, once to keep it
        SCALE_READS[] = 0
        rr = Xoshiro(5)
        kept = sum(1:10_000) do _
            length(GEMS.sample_scaled_contacts!(Individual[], Individual[], ContactparameterSampling(2.0), ScaleReadSetting(),
                1, inds, Int16(1), rr, plans, cntnr, 1.0f0, 1.0f0; thin = 0.1f0))
        end
        @test SCALE_READS[] == 2 * kept
        @test isapprox(kept / 10_000, 0.2; atol = 0.02)

        plain = ActivityPlanStore()
        scaled = ActivityPlanStore()
        empty_cntnr = SettingsContainer()
        draws = Individual[]
        rng = Xoshiro(11)
        sampled(s, p, s_host, bound, thin; replace = true, store = plain) = GEMS.sample_scaled_contacts!(Individual[], draws,
            with_replace(contact_sampling_method(s), replace, 1), s, 1, p, Int16(1), rng, store, empty_cntnr, Float32(s_host),
            Float32(bound); thin = Float32(thin))

        # contacts thin by `thin` whether the host draws once, several times, or against a raised bound
        hh = Household(id = Int32(1), contact_sampling_method = ContactparameterSampling(20.0),
                       individuals = [Individual(id = Int32(20 + j), age = 30, sex = 1) for j in 1:10])
        present = GEMS.living_members(hh, empty_cntnr)
        n = 4000
        mean_contacts(args...) = sum(_ -> length(sampled(args...)), 1:n) / n
        @test isapprox(mean_contacts(hh, present, 0.5, 1, 0.3), 3.0; atol = 0.15)
        @test isapprox(mean_contacts(hh, present, 2.5, 1, 0.3), 15.0; atol = 0.4)
        @test isapprox(mean_contacts(hh, present, 1, 2.5, 0.3), 6.0; atol = 0.25)

        # thinning acts per draw: five single draws give Binomial(5, 0.2), not one thinned call
        hh_r = Household(id = Int32(2), contact_sampling_method = RandomSampling(),
                         individuals = [Individual(id = Int32(40 + j), age = 30, sex = 1) for j in 1:10])
        p_r = GEMS.living_members(hh_r, empty_cntnr)
        counts = [length(sampled(hh_r, p_r, 5, 1, 0.2)) for _ in 1:20_000]
        @test isapprox(mean(counts), 1.0; atol = 0.03)
        @test isapprox(var(counts), 0.8; atol = 0.05)
        @test isapprox(count(==(0), counts) / length(counts), 0.8^5; atol = 0.015)

        # without replacement, uncapped: the meeting rate thins by `thin`
        n = 20_000
        hh4 = Household(id = Int32(4), contact_sampling_method = ContactparameterSampling(3.0),
                        individuals = [Individual(id = Int32(60 + j), age = 30, sex = 1) for j in 1:10])
        p4 = GEMS.living_members(hh4, empty_cntnr)
        plan_add!(scaled, p4[2], PlanEntry(Household, Int32(4), Int32(2), 0.5))
        hits = count(_ -> p4[2] in sampled(hh4, p4, 1.5, 1.5, 0.4; replace = false, store = scaled), 1:n)
        @test isapprox(hits / n, 0.4 * 0.75 * 3 / 9; atol = 0.012)

        # capped: four calls draw it m ~ Binomial(4, 1/3) times at 0.6 each, capped at 1, then thinned
        hh5 = Household(id = Int32(5), contact_sampling_method = RandomSampling(),
                        individuals = [Individual(id = Int32(80 + j), age = 30, sex = 1) for j in 1:4])
        p5 = GEMS.living_members(hh5, empty_cntnr)
        plan_add!(scaled, p5[2], PlanEntry(Household, Int32(5), Int32(2), 1.2))
        meets = count(_ -> p5[2] in sampled(hh5, p5, 2, 2, 0.5; replace = false, store = scaled), 1:n)
        @test isapprox(meets / n, 0.5 * (0.6 * 32 + 33) / 81; atol = 0.02)

        # every scale a host spreads with stays within its setting's bound, with random scales and inactive entries
        BASE_FOLDER = dirname(dirname(pathof(GEMS)))
        sim = Simulation(population = joinpath(BASE_FOLDER, "test/testdata/people_muenster.jld2"),
            settingsfile = joinpath(BASE_FOLDER, "test/testdata/settings_muenster.jld2"),
            global_setting = true, infected_fraction = 0.0, seed = 1)
        mplans = activity_plans(sim)
        srng = Xoshiro(17)
        for ind in individuals(sim)[1:3:end], k in plan_slots(mplans, ind)
            e = mplans.entries[k]
            set_scale!(sim, ind, setting_type_from_index(setting_type_index(e)), GEMS.setting_id(e), 3 * rand(srng))
            rand(srng) < 0.1 && entry_active!(mplans, ind, k, false)
        end
        GEMS.repack_dirty_pools!(GEMS.settingscontainer(sim))
        within = true
        for ind in individuals(sim)
            GEMS._foreach_spread_setting(ind, sim, GEMS._draw_at_visit) do s, pos, drawn
                within &= GEMS._membership_scale(mplans, ind, s, GEMS.settingscontainer(sim)) <= GEMS._scale_bound(s)
            end
        end
        @test within
    end

    @testset "Present contact sampling" begin
        # E[w / (w + Y)], Y the summed weight of `others` present, given as (weight, presence) pairs; summed over
        # how many of each kind are present
        function weighted_share(w, others)
            kinds = collect(countmap(others))
            function over(c, present)
                c > length(kinds) && return w / (w + present)
                (wk, pk), nk = kinds[c]
                return sum(binomial(nk, m) * pk^m * (1 - pk)^(nk - m) * over(c + 1, present + m * wk) for m in 0:nk)
            end
            return over(1, 0.0)
        end
        # the rate at which host `i` meets each member, for scales `s` as stored, the host's contact rate `r`
        # and draw weights `w(i, j)`
        function model_rates(s, i, r, w = (i, j) -> 1.0)
            q = Float64.(Float16.(s))
            return [j == i || w(i, j) == 0 ? 0.0 :
                    r * q[i] * q[j] * weighted_share(w(i, j), [(w(i, l), min(q[l], 1.0)) for l in eachindex(q) if l != i && l != j])
                    for j in eachindex(q)]
        end
        # a scale as a plan entry stores it
        stored(x) = Float64(Float16(x))
        # a mean of `n` Poisson counts against its rate
        agrees(mean, rate, n) = abs(mean - rate) < 4 * sqrt(rate / n) + 1e-12
        # the mean contacts with each of `members` over `n` calls of `draw`
        function mean_contacts(draw, members, n)
            counts = zeros(length(members))
            for _ in 1:n, c in draw()
                counts[findfirst(m -> m === c, members)] += 1
            end
            return counts ./ n
        end
        spread(s, plans, cntnr, members, i, bound, rng; csm = contact_sampling_method(s), replace = true, kwargs...) =
            GEMS.sample_scaled_contacts!(Individual[], Individual[], with_replace(csm, replace, 1), s, i, members, Int16(1), rng,
                plans, cntnr, GEMS._membership_scale(plans, members[i], s, cntnr), Float32(bound); kwargs...)

        cntnr = SettingsContainer()
        # a household of members with scales `s` and ages `ages`, sampled with `csm`
        function household(s, r; csm = ContactparameterSampling(Float64(r)), ages = fill(30, length(s)))
            # local, or the testset's own `plans`, `inds` and `hh` would be reassigned
            local plans, inds, hh
            plans = ActivityPlanStore()
            inds = [Individual(id = Int32(j), age = ages[j], sex = 1) for j in eachindex(s)]
            for j in eachindex(s)
                s[j] == 1 || plan_add!(plans, inds[j], PlanEntry(Household, Int32(1), Int32(j), s[j]))
            end
            hh = Household(id = Int32(1), contact_sampling_method = csm, individuals = inds)
            return hh, plans, GEMS.living_members(hh, cntnr)
        end
        r = 4.0
        n = 40_000
        rng = Xoshiro(1)

        # a grandchild at 0.1 leaves the couple almost all their contacts, and a spouse's total at r
        s = [1, 1, 0.1]
        hh, plans, p = household(s, r)
        m = mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng), p, n)
        @test all(agrees.(m, model_rates(s, 1, r), n))
        @test agrees(sum(m), r, n)

        # mixed scales, one above 1: the model's symmetric rates, whatever the bound
        s = [0.5, 1, 0.25, 0.8, 2.0]
        @test model_rates(s, 1, r)[5] ≈ model_rates(s, 5, r)[1]
        hh, plans, p = household(s, r)
        for bound in (2, 3), host in (1, 5)
            m = mean_contacts(() -> spread(hh, plans, cntnr, p, host, bound, rng), p, n)
            @test all(agrees.(m, model_rates(s, host, r), n))
        end

        # a member at scale 0, or with its entry inactive, is as if it weren't there
        hh, plans, p = household([1, 1, 0], r)
        @test agrees(mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng), p, n)[2], r, n)
        hh, plans, p = household([1, 1, 1], r)
        plan_add!(plans, p[3], PlanEntry(Household, Int32(1), Int32(3), 1.0))
        entry_active!(plans, p[3], GEMS.plan_slot(plans, p[3], Household), false)
        m = mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng), p, n)
        @test agrees(m[2], r, n) && m[3] == 0

        # a hospitalized member drains: the others keep meeting at the rate they had with it there
        hh, plans, p = household([1, 1, 1], r)
        p[3].hospital_demands = Int16(1)
        m = mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng), p, n)
        @test agrees(m[2], r / 2, n) && m[3] == 0

        # many drawn absent before one is present, and attempts where nobody is, which totals show
        n_long = 100_000
        for s in ([1.0; 1.0; fill(0.05, 40)], [1.0; fill(0.05, 40)])
            hh, plans, p = household(s, r)
            m = mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng), p, n_long)
            rates = model_rates(s, 1, r)
            @test agrees(m[2], rates[2], n_long) && agrees(sum(m), sum(rates), n_long)
        end

        # a count drawn ahead of the visit and thinned to it, with `thin`
        s = [1, 1, 0.1]
        hh, plans, p = household(s, r)
        draw_ahead() = GEMS._ContactDraw(gems_rand(rng, Poisson(8.0)), 8.0)
        m = mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng; thin = 0.5f0, drawn = draw_ahead()), p, n)
        @test all(agrees.(m, 0.5 .* model_rates(s, 1, r), n))

        # picking by weight relies on the draw weights GEMS assumes: uniform for ContactparameterSampling
        hh, plans, p = household(ones(8), r)
        csm = contact_sampling_method(hh)
        @test GEMS._knows_draw_weights(csm) && all(c -> GEMS._draw_weight(csm, p[1], c) == 1, p[2:end])
        picks = mean_contacts(() -> sample_k_contacts!(Individual[], csm, hh, 1, p, Int16(1), 1, rng), p, 70_000)
        @test picks[1] == 0 && all(x -> abs(x - 1 / 7) < 4 * sqrt(1 / 7 * 6 / 7 / 70_000), picks[2:end])

        # age weights: children (age 5) meet children with weight 1 and adults (age 35) with 0.1; adults the reverse
        mixing = zeros(10, 10)
        mixing[1, 1] = mixing[4, 4] = 1.0
        mixing[1, 4] = mixing[4, 1] = 0.1
        age_based(mx = mixing) = AgeBasedContactSampling(r, 10, ContactMatrix{Float64}(mx, 10, 100), Float64[])
        age_weight(ages) = (i, j) -> mixing[ages[i] ÷ 10 + 1, ages[j] ÷ 10 + 1]
        @test GEMS._knows_draw_weights(age_based())
        ages = [5; fill(35, 4); 5; 5]
        hh, plans, p = household(ones(7), r; csm = age_based(), ages = ages)
        csm = contact_sampling_method(hh)
        @test all(j -> GEMS._draw_weight(csm, p[1], p[j]) == age_weight(ages)(1, j), 2:7)
        picks = mean_contacts(() -> sample_k_contacts!(Individual[], csm, hh, 1, p, Int16(1), 1, rng), p, 70_000)
        shares = [0.0; [age_weight(ages)(1, j) for j in 2:7] ./ sum(age_weight(ages)(1, j) for j in 2:7)]
        @test all(j -> abs(picks[j] - shares[j]) < 4 * sqrt(shares[j] * (1 - shares[j]) / 70_000) + 1e-12, 2:7)

        # a child with another child at 0.1 and 8 adults keeps its rate, now spent on the adults present
        s = [1.0; 0.1; ones(8)]
        ages = [5; 5; fill(35, 8)]
        hh, plans, p = household(s, r; csm = age_based(), ages = ages)
        rate = contact_rate(contact_sampling_method(hh), hh, 1, p, Int16(1))
        m_host = mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng), p, n)
        @test all(agrees.(m_host, model_rates(s, 1, rate, age_weight(ages)), n))
        @test agrees(sum(m_host), rate, n)

        # its rate counts every member: a child with one adult gets 2 * 0.1 / 1.1 of cp, with another child at
        # scale 0 too, 3 * 1.1 / (2 * 2.1), all with the adult
        hh, plans, p = household([1, 1], r; csm = age_based(), ages = [5, 35])
        @test agrees(mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng), p, n)[2], r * 2 * 0.1 / 1.1, n)
        hh, plans, p = household([1, 1, 0], r; csm = age_based(), ages = [5, 35, 5])
        @test agrees(mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng), p, n)[2], r * 3 * 1.1 / (2 * 2.1), n)

        # picking by weight: everyone present one time in 20, so long draws are common
        s = [1.0; fill(0.05, 40)]
        ages = [5; fill(5, 30); fill(35, 10)]
        hh, plans, p = household(s, r; csm = age_based(), ages = ages)
        rate = contact_rate(contact_sampling_method(hh), hh, 1, p, Int16(1))
        rates = model_rates(s, 1, rate, age_weight(ages))
        m_host = mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng), p, n_long)
        @test agrees(sum(m_host[2:31]), sum(rates[2:31]), n_long) && agrees(sum(m_host[32:41]), sum(rates[32:41]), n_long)
        # nobody the host can draw is present: every attempt is lost, and each ends
        children_only = copy(mixing)
        children_only[1, 4] = 0.0
        hh, plans, p = household([1, 0, 1, 1], r; csm = age_based(children_only), ages = [5, 5, 35, 35])
        @test sum(mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng), p, 1_000)) == 0

        # draw weights GEMS doesn't know: exact while those present carry the host's weight, and the attempt
        # is given up after as many draws as there are others
        # (with the fractional members all absent, 9 draws all miss with chance (5/14)^9, about 1e-4)
        s = [1, 0.5, 1, 1, 0.3, 1, 1, 0.8, 1, 1]
        hh, plans, p = household(s, r; csm = WeightedTestSampler(r))
        @test !GEMS._knows_draw_weights(contact_sampling_method(hh))
        m_host = mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng), p, n)
        @test all(agrees.(m_host, model_rates(s, 1, r, (i, j) -> iseven(j) ? 2.0 : 1.0), n))
        hh, plans, p = household([1, 0, 0, 0], r; csm = WeightedTestSampler(r))
        @test sum(mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng), p, 1_000)) == 0

        # under one key, 40 members are present as 40 independent coins would have them; with the key given,
        # nothing is drawn from `rng`
        n_keys = 20_000
        below = [count(id -> first(GEMS._is_present(0.05f0, Int32(id), UInt64(2key + 1), rng)), 1:40) for key in 1:n_keys]
        @test abs(mean(below) - 2) < 4 * sqrt(1.9 / n_keys)
        @test abs(mean(==(0), below) - 0.95^40) < 4 * sqrt(0.95^40 * (1 - 0.95^40) / n_keys)

        # a year of two classes; members 5 and 6 are in both, at scales `scale(id, class)`
        function school(scale; csm = ContactparameterSampling(r), ages = fill(30, 10))
            # local, or the testset's variables of these names would be reassigned
            local scntnr, inds, cs, yr, pop, frame
            scntnr = SettingsContainer()
            add_types!(scntnr, [SchoolClass, SchoolYear])
            inds = [Individual(id = Int32(j), age = ages[j], sex = 1) for j in 1:10]
            cs = [SchoolClass(id = Int32(1), individuals = inds[1:6], contained = Int32(1)),
                  SchoolClass(id = Int32(2), individuals = inds[5:10], contained = Int32(1))]
            yr = SchoolYear(id = Int32(1), contains = Int32[1, 2], contact_sampling_method = csm)
            for x in vcat(cs, [yr]); GEMS.add!(scntnr, x); end
            GEMS.build_pools!(scntnr)
            pop = Population(inds)
            for (k, c) in enumerate(cs), mem in individuals(c)
                assign_settings!(pop, mem, SchoolClass => k; scale = scale(id(mem), k))
            end
            assign_member_indices!(pop, scntnr)
            GEMS.repack_dirty_pools!(scntnr)
            frame = GEMS.living_members(yr, scntnr)
            return scntnr, activity_plans(pop), inds, cs, yr, frame
        end
        frame_pos(frame, ind) = findfirst(m -> m === ind, frame)

        # a closed class drains its members, and halves members of both classes at 0.5 in each
        scntnr, splans, inds, cs, yr, frame = school((j, k) -> j in (5, 6) ? 0.5 : 1.0)
        close!(cs[2])
        host = frame_pos(frame, inds[1])
        m = mean_contacts(() -> spread(yr, splans, scntnr, frame, host, GEMS._scale_bound(yr), rng), frame, n)
        open_rate = r / (length(frame) - 1)
        expected = [mem === inds[1] ? 0.0 : id(mem) in (5, 6) ? open_rate / 2 : id(mem) <= 4 ? open_rate : 0.0 for mem in frame]
        @test all(agrees.(m, expected, n))
        # replay ignores closures, so it gives the rates with every class open
        past = mean_contacts(frame, n) do
            GEMS._draw_past_contacts_at!(Individual[], Individual[], contact_sampling_method(yr), yr, host, frame, Int16(1),
                rng, splans, scntnr, GEMS._membership_scale(splans, inds[1], yr, scntnr), GEMS._scale_bound(yr))
        end
        @test all(agrees.(past, [mem === inds[1] ? 0.0 : open_rate for mem in frame], n))

        # member 5 above 1 in the class that closes: always present, and met at its scale in the open class
        scntnr, splans, inds, cs, yr, frame = school((j, k) -> j == 5 && k == 1 ? 1.5 : 1.0)
        host = frame_pos(frame, inds[10])
        sampled() = mean_contacts(() -> spread(yr, splans, scntnr, frame, host, GEMS._scale_bound(yr), rng), frame, n)
        @test agrees(sampled()[frame_pos(frame, inds[5])], 1.5 * open_rate, n)
        close!(cs[1])
        m = sampled()
        @test agrees(m[frame_pos(frame, inds[5])], open_rate, n) && all(m[frame_pos(frame, inds[j])] == 0 for j in 1:4)

        # every scale 1 and a closed class: the same contacts and random numbers as drawing, then thinning
        for csm in (ContactparameterSampling(r), age_based())
            scntnr, splans, inds, cs, yr, frame = school((j, k) -> 1.0; csm = csm, ages = repeat([5, 35], 5))
            close!(cs[2])
            bound = GEMS._scale_bound(yr)
            same = true
            for (pos, host) in enumerate(frame), seed in 1:20
                s_host = GEMS._membership_scale(splans, host, yr, scntnr)
                s_host > 0 || continue
                r1 = Xoshiro(seed)
                r2 = copy(r1)
                walked = spread(yr, splans, scntnr, frame, pos, bound, r1)
                rate = GEMS._visit_rate(contact_rate(csm, yr, pos, frame, Int16(1)), s_host, bound, 1.0f0)
                thinned = sample_k_contacts!(Individual[], csm, yr, pos, frame, Int16(1), gems_rand(r2, Poisson(rate)), r2)
                GEMS._thin_by_scale!(thinned, bound, splans, yr, scntnr, r2)
                same &= walked == thinned && r1 == r2
            end
            @test same
        end

        # RandomSampling: each call an attempt among those present, at rate 1 per call
        for (s, host, bound) in (([1, 1, 0.1], 1, 1), ([0.5, 1, 0.25, 0.8, 2.0], 5, 2))
            hh, plans, p = household(s, r; csm = RandomSampling())
            m_host = mean_contacts(() -> spread(hh, plans, cntnr, p, host, bound, rng), p, n)
            @test all(agrees.(m_host, model_rates(s, host, 1.0), n))
        end
        s = [1.0; fill(0.05, 40)]
        hh, plans, p = household(s, r; csm = RandomSampling())
        @test agrees(sum(mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng), p, n_long)), sum(model_rates(s, 1, 1.0)),
            n_long)
        # presence is drawn per attempt, not per visit: a host at 2 meets a grandchild at 0.1 in each of its 4
        # attempts with 0.1 * 1/2 * 1/2 (present, picked, kept), independently; per visit it would be 1/40 of the time
        hh, plans, p = household([2.0, 1.0, 0.1], r; csm = RandomSampling())
        twice = count(_ -> count(c -> c === p[3], spread(hh, plans, cntnr, p, 1, 2, rng)) >= 2, 1:n_long) / n_long
        q = 0.025
        expected = 1 - (1 - q)^4 - 4q * (1 - q)^3
        @test abs(twice - expected) < 4 * sqrt(expected * (1 - expected) / n_long)
        # a sampler without contact rate or traits keeps the old formula: everyone counts in the group size
        hh, plans, p = household([1, 1, 0.1], r; csm = PlainTestSampler(RandomSampling()))
        @test all(agrees.(mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng), p, n), [0, 0.5, stored(0.1) / 2], n))
        # it warns once that absent members cost those present their contacts, with or without replacement
        for replace in (true, false)
            GEMS._ABSENT_DRAWN_WARNED[] = false
            @test_logs (:warn, r"can't draw among the members present") match_mode = :any begin
                for _ in 1:200; spread(hh, plans, cntnr, p, 1, 1, rng; replace = replace); end
            end
            @test_logs min_level = Logging.Warn begin
                for _ in 1:200; spread(hh, plans, cntnr, p, 1, 1, rng; replace = replace); end
            end
        end
        # but not while everyone is present, nor for samplers that draw among those present
        GEMS._ABSENT_DRAWN_WARNED[] = false
        hh1, plans1, p1 = household([1, 1, 1], r; csm = PlainTestSampler(RandomSampling()))
        for replace in (true, false), _ in 1:200
            spread(hh1, plans1, cntnr, p1, 1, 1, rng; replace = replace)
        end
        for (csm, replace) in ((ContactparameterSampling(Float64(r)), false), (RandomSampling(), false), (RandomSampling(), true)),
                _ in 1:200
            spread(hh, plans, cntnr, p, 1, 1, rng; csm = csm, replace = replace)
        end
        @test !GEMS._ABSENT_DRAWN_WARNED[]

        # without replacement: E[min(K, 1+X)/(1+X)] for the sampler's count K (`k_dist` over 0, 1, …) and X the
        # number of `ps` present, the chance a member is walked
        function walk_share(k_dist, ps)
            dist = [1.0]
            for p in ps
                dist = [dist; 0.0] .* (1 - p) .+ [0.0; dist] .* p
            end
            return sum(k_dist[k + 1] * dist[x + 1] * min(k, 1 + x) / (1 + x) for k in 0:(length(k_dist) - 1), x in 0:(length(dist) - 1))
        end
        # ContactparameterSampling's count without replacement: Poisson(cp), at most the `m` others
        capped_poisson(cp, m) = [[pdf(Poisson(cp), k) for k in 0:(m - 1)]; ccdf(Poisson(cp), m - 1)]
        # the chance host `i` meets each member in one tick, while no member's merged weight caps
        function walk_rates(s, i, k_dist, s_host_thin)
            q = stored.(s)
            return [j == i ? 0.0 : s_host_thin * q[j] * walk_share(k_dist, [min(q[l], 1.0) for l in eachindex(q) if l != i && l != j])
                    for j in eachindex(q)]
        end
        s = [1, 0.5, 0.3, 1, 0.8]
        for (csm, k_dist) in ((ContactparameterSampling(3.0), capped_poisson(3.0, 4)), (RandomSampling(), [0.0, 1.0]))
            hh, plans, p = household(s, r; csm = csm)
            # one call (r <= 1, thinned), and two calls merged (r = 2)
            for (bound, thin) in ((1, 0.5f0), (2, 1.0f0))
                m_host = mean_contacts(() -> spread(hh, plans, cntnr, p, 1, bound, rng; replace = false, thin = thin), p, n)
                @test all(agrees.(m_host, walk_rates(s, 1, k_dist, thin), n))
            end
            calls = [spread(hh, plans, cntnr, p, 1, 1, rng; replace = false) for _ in 1:2_000]
            @test all(cs -> allunique(cs) && all(c -> c !== p[1], cs), calls)
        end
        # long walks list the members left: 39 others present one time in 20
        s = [1.0; fill(0.05, 39)]
        hh, plans, p = household(s, r; csm = ContactparameterSampling(3.0))
        m_host = mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 1, rng; replace = false), p, n)
        @test all(agrees.(m_host, walk_rates(s, 1, capped_poisson(3.0, 39), 1.0), n))
        # beyond s_host * s_c = 1 a member's merged weight caps: 4 calls, each walking it with q, kept with m * s_c / 2
        s = [2.0, 0.8, 1.0, 0.3]
        hh, plans, p = household(s, r; csm = ContactparameterSampling(2.0))
        m_host = mean_contacts(() -> spread(hh, plans, cntnr, p, 1, 2, rng; replace = false), p, n)
        for j in 2:4
            q_j = walk_share(capped_poisson(2.0, 3), [min(stored(s[l]), 1.0) for l in 2:4 if l != j])
            capped = sum(pdf(Binomial(4, q_j), m) * min(1.0, m * stored(s[j]) / 2) for m in 0:4)
            @test agrees(m_host[j], capped, n)
        end

        # every scale 1: the same contacts and random numbers as the old paths, with replacement (RandomSampling,
        # `thin < 1`, a closed class) and without (both samplers, one call and merged calls)
        function same_as_old(s, splans, scntnr, members, csm, replace, bound, thin)
            same = true
            for (pos, host) in enumerate(members), seed in 1:10
                GEMS._membership_scale(splans, host, s, scntnr) > 0 || continue
                r1 = Xoshiro(seed)
                r2 = copy(r1)
                walked = spread(s, splans, scntnr, members, pos, bound, r1; csm = csm, replace = replace, thin = thin)
                old = spread(s, splans, scntnr, members, pos, bound, r2; csm = PlainTestSampler(csm), replace = replace, thin = thin)
                same &= walked == old && r1 == r2
            end
            return same
        end
        scntnr, splans, inds, cs, yr, frame = school((j, k) -> 1.0; csm = RandomSampling())
        close!(cs[2])
        @test all(same_as_old(yr, splans, scntnr, frame, RandomSampling(), true, bound, thin) for bound in (1, 2), thin in (1.0f0, 0.3f0))
        hh, plans, p = household(ones(6), r)
        @test all(same_as_old(hh, plans, cntnr, p, csm, false, bound, 1.0f0)
                  for csm in (ContactparameterSampling(r), RandomSampling()), bound in (1, 2))
    end

    @testset "Contact survey of one-person settings" begin
        n = 20
        df = DataFrame(id = Int32.(1:n), sex = Int8.(zeros(n)), age = Int8.(fill(30, n)),
                       household = Int32.(1:n))
        sim = Simulation(population = Population(df), household_contacts = RandomSampling(), seed = 1)
        # nobody has anyone to meet, which must give no contacts rather than a sampler error
        @test nrow(GEMS.contact_samples(sim, Household, false)) == 0
        @test all(==(-1), GEMS.contact_samples(sim, Household, true).b_id)
    end

    @testset "Contact survey asks only who attends" begin
        n = 20
        df = DataFrame(id = Int32.(1:n), sex = Int8.(zeros(n)), age = Int8.(fill(30, n)),
                       household = Int32.(cld.(1:n, 2)))
        sim = Simulation(population = Population(df), household_contacts = RandomSampling(), seed = 1)
        @test nrow(GEMS.contact_samples(sim, Household, false)) > 0
        # closed households keep their members, but nobody in them answers
        foreach(close!, households(sim))
        @test nrow(GEMS.contact_samples(sim, Household, true)) == 0
        foreach(open!, households(sim))
        # nor does anyone with scale 0, who would otherwise be logged without contacts
        foreach(ind -> set_scale!(sim, ind, Household, household_id(ind, sim), 0.0), individuals(sim))
        @test nrow(GEMS.contact_samples(sim, Household, true)) == 0
    end

    @testset "Gate: scales act on both ends" begin
        n = 1000
        df = DataFrame(id = Int32.(1:2n), sex = Int8.(zeros(2n)), age = Int8.(fill(30, 2n)),
                       household = Int32.(repeat(1:n, inner = 2)))

        # share of second members caught at home on the first infectious tick, with the first
        # (`:host`) or the second (`:contact`) member of every household at scale `s`
        function caught(scaled::Symbol, s::Float64, rate::Float64, csm)
            p = Pathogen(id = 1, name = "TestPathogen",
                progressions = [Asymptomatic(
                    exposure_to_infectiousness_onset = 0,
                    infectiousness_onset_to_recovery = 7)],
                transmission_function = ConstantTransmissionRate(transmission_rate = rate))
            ids = scaled === :host ? Int32.(1:2:2n) : Int32.(2:2:2n)
            table = DataFrame(id = ids, setting_type = fill("Household", n),
                              setting_id = Int32.(div.(ids .+ 1, 2)), scale = fill(s, n))
            sim = Simulation(population = Population(df; memberships = table), pathogens = (p,),
                infected_fraction = 0.0, household_contacts = csm, seed = 42)
            for k in 1:2:2n
                infect!(individuals(sim)[k], sim)
            end
            GEMS.flush_pending_infections!(sim)
            step!(sim)
            step!(sim)
            return nrow(filter(r -> iseven(r.id_b) && r.tick == 1 && r.setting_type == 'h', infections(sim))) / n
        end

        # one contact per tick and every contact infects, so the scale is the share caught
        @test caught(:contact, 1.0, 1.0, RandomSampling()) == 1.0
        @test isapprox(caught(:contact, 0.5, 1.0, RandomSampling()), 0.5; atol = 0.06)
        @test isapprox(caught(:host, 0.5, 1.0, RandomSampling()), 0.5; atol = 0.06)
        # above 1: Poisson(2) attempts on the one housemate, each infecting with 0.3
        @test isapprox(caught(:contact, 2.0, 0.3, ContactparameterSampling(1.0)), 1 - exp(-0.6); atol = 0.05)
        @test isapprox(caught(:host, 2.0, 0.3, ContactparameterSampling(1.0)), 1 - exp(-0.6); atol = 0.05)
    end
end

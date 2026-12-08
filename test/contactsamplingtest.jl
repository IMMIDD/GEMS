@testset "Contact Sampling" begin
           
    # create testsets for each ContactSamplingMethod known in GEMS
    @testset "RandomSampling" begin

        # create RandomSampling Object (rs)
        rs = RandomSampling()

        # initial infectant
        i = Individual(id = 42, age = 21, sex = 0, household=1)

        # other individuals in the household
        indis = [Individual(id = j, age = 18, sex = 1, household=1) for j in 0:10]
        i_index = 6
        insert!(indis, i_index, i)
        
        # create Household setting based on the individuals
        h = Household(id = 1, individuals = indis, contact_sampling_method = rs)

        # create empty setting
        empty_h = Household(id = 2, individuals = Vector{Individual}(), contact_sampling_method = rs)

        # for these tests we assume that "present_inds" is equal to the individuals in "h" (so every individual of "h" is "present")

        # RandomSampling should only sample 1 contact
        @test length(sample_contacts(rs, h, i_index, individuals(h), GEMS.DEFAULT_TICK, rng = Xoshiro())) == 1
        
        # all "ContactSamplingMethod"s should return vectors of individuals 
        @test typeof(sample_contacts(rs, h, i_index, individuals(h), GEMS.DEFAULT_TICK, rng = Xoshiro())) == Vector{Individual}

        # Sampling from a setting where no individual is present should result in an error
        @test_throws ArgumentError sample_contacts(rs, empty_h, i_index, individuals(empty_h), GEMS.DEFAULT_TICK, rng = Xoshiro())
    end

    @testset "ContactParameterSampling" begin

        # create ContactparameterSampling Object
        cps = ContactparameterSampling(2)

        # initial infectant
        i = Individual(id = 42, age = 21, sex = 0, household=1)

        # other individuals in the household
        indis = [Individual(id = j, age = 18, sex = 1, household=1) for j in 0:10]
        i_index = 6
        insert!(indis, i_index, i)
        
        # create Household setting based on the individuals
        h = Household(id = 1, individuals = indis, contact_sampling_method = cps)

        # create empty setting
        empty_h = Household(id = 2, individuals = Vector{Individual}(), contact_sampling_method = cps)

        # for these tests we assume that "present_inds" is equal to the individuals in "h" (so every individual of "h" is "present")
        
        # all "ContactSamplingMethod"s should return vectors of individuals 
        @test typeof(sample_contacts(cps, h, i_index, individuals(h), GEMS.DEFAULT_TICK, rng = Xoshiro())) == Vector{Individual}

        # Sampling from a setting where no individual is present should result in an error
        @test_throws ArgumentError sample_contacts(cps, empty_h, i_index, individuals(empty_h), GEMS.DEFAULT_TICK, rng = Xoshiro())

        # Test that sample_contacts avoids self-sampling the input individual
        for _ in 1:10
            contacts = sample_contacts(cps, h, i_index, individuals(h), GEMS.DEFAULT_TICK, rng = Xoshiro())
            @test all(contact.id != i.id for contact in contacts)
        end

        # Test that sample_contacts with replace=false avoids self-sampling and produces unique contacts
        for _ in 1:10
            contacts = sample_contacts(cps, h, i_index, individuals(h), GEMS.DEFAULT_TICK, replace=false, rng = Xoshiro())
            @test all(contact.id != i.id for contact in contacts)
            @test length(unique([contact.id for contact in contacts])) == length(contacts)
        end

        # replace defaults to true and is settable via constructors and config parameters
        @test GEMS.with_replacement(cps)
        @test !GEMS.with_replacement(ContactparameterSampling(2, false))
        @test !GEMS.with_replacement(ContactparameterSampling(contactparameter = 2.0, replace = false))
        csm = create_contact_sampling_method(Dict("type" => "ContactparameterSampling",
            "parameters" => Dict("contactparameter" => 2, "replace" => false)))
        @test csm isa ContactparameterSampling && !GEMS.with_replacement(csm)
        @test GEMS.with_replacement(RandomSampling())

        # an omitted replace keyword follows the method's field
        no_repl = ContactparameterSampling(50, false)
        contacts = sample_contacts(no_repl, h, i_index, individuals(h), GEMS.DEFAULT_TICK, rng = Xoshiro(1))
        @test length(contacts) <= length(indis) - 1
        @test length(unique(c.id for c in contacts)) == length(contacts)
    end

    @testset "AgeBasedContactSampling" begin
        BASE_FOLDER = dirname(dirname(pathof(GEMS)))
        m = hcat([[rand() for i = 1:10] for i = 1:10]...)
        m = m .* hcat([vec(1 ./ sum(m, dims=2)) for _ =1:10]...) # normalization of each row
        abcs_null = AgeBasedContactSampling(0.0, 10, ContactMatrix{Float64}(m, 10, 100), Float64[])
        abcs1 = AgeBasedContactSampling(1.0, 10, ContactMatrix{Float64}(m, 10, 100), Float64[])
        abcs2 = AgeBasedContactSampling(2.0, 10, ContactMatrix{Float64}(m, 10, 100), Float64[])
        abcs3 = AgeBasedContactSampling(3.0, 10, ContactMatrix{Float64}(m, 10, 100), Float64[])
        abcs100 = AgeBasedContactSampling(contactparameter=100.0, interval=5, contact_matrix_file=BASE_FOLDER * "/test/testdata/contact_matrix.txt")

        # initial infectant
        i = Individual(id = 1, age = floor(Int, rand(Uniform(1, 100))), sex = floor(Int, rand(Uniform(0, 2))), household=1)

        # other individuals in the household
        indis = [Individual(id = j, age = floor(Int, rand(Uniform(1, 100))), sex = floor(Int, rand(Uniform(0, 2))), household=1) for j in 2:10000]
        i_index = 6
        insert!(indis, i_index, i)

        # create Household setting based on the individuals
        h1 = Household(id = 1, individuals = indis, contact_sampling_method = abcs1)
        h2 = Household(id = 2, individuals = indis, contact_sampling_method = abcs2)
        h3 = Household(id = 3, individuals = indis, contact_sampling_method = abcs3)
        h100 = Household(id = 4, individuals = indis, contact_sampling_method = abcs100)
        hnull = Household(id = 5, individuals = indis, contact_sampling_method = abcs_null)

        # Sampling from a setting where with expected contacts is zero returns no individuals
        @test length(sample_contacts(abcs_null, hnull, i_index, individuals(hnull), GEMS.DEFAULT_TICK, rng = Xoshiro())) == 0

        # AgeBasedContactSampling should return vectors of individuals 
        @test typeof(sample_contacts(abcs_null, hnull, i_index, individuals(hnull), GEMS.DEFAULT_TICK, rng = Xoshiro())) == Vector{Individual}

        # Contact counts are Poisson(λ), so the mean of `n` draws has standard error √(λ/n).
        # The tolerance scales with λ: a flat ±1 would be only 3.2 SE at λ = 100.
        n = 1000
        rng = Xoshiro(42)
        tol(λ) = 5 * sqrt(λ / n)
        mean_contacts(abcs, h) = mean(length(sample_contacts(abcs, h, i_index, individuals(h), GEMS.DEFAULT_TICK, rng = rng)) for _ = 1:n)

        @test abs(mean_contacts(abcs1, h1) - 1.0) < tol(1.0)
        @test abs(mean_contacts(abcs2, h2) - 2.0) < tol(2.0)
        @test abs(mean_contacts(abcs3, h3) - 3.0) < tol(3.0)
        @test abs(mean_contacts(abcs100, h100) - 100.0) < tol(100.0)

        # create empty setting
        empty_h = Household(id = 2, individuals = Vector{Individual}(), contact_sampling_method = abcs1)

        # Sampling from a setting where no individual is present should result in an error
        @test_throws ArgumentError sample_contacts(abcs1, empty_h, i_index, individuals(empty_h), GEMS.DEFAULT_TICK, rng = Xoshiro())

        # replace=false avoids self-sampling and produces unique contacts
        for _ in 1:10
            contacts = sample_contacts(abcs3, h3, i_index, individuals(h3), GEMS.DEFAULT_TICK, replace = false, rng = Xoshiro())
            @test all(c -> c.id != i.id, contacts)
            @test length(unique(c.id for c in contacts)) == length(contacts)
        end

        # replace defaults to true and is settable via both constructors
        @test GEMS.with_replacement(abcs1)
        @test !GEMS.with_replacement(AgeBasedContactSampling(1.0, 10, ContactMatrix{Float64}(m, 10, 100), Float64[], false))
        @test !GEMS.with_replacement(AgeBasedContactSampling(contactparameter = 1.0, interval = 5,
            contact_matrix_file = BASE_FOLDER * "/test/testdata/contact_matrix.txt", replace = false))

    end

@testset "sample_contacts positional wrapper" begin
        rs = RandomSampling()
        indivs = [Individual(id = j, age = 18, sex = 1, household = 1) for j in 0:10]
        h = Household(id = 1, individuals = indivs, contact_sampling_method = rs)

        result = sample_contacts(rs, h, 1, indivs, GEMS.DEFAULT_TICK, true, Xoshiro(42))
        @test result isa Vector{Individual}
        @test length(result) == 1
    end

    @testset "Buffer-aware Sampling" begin
        rs = RandomSampling()
        indis = [Individual(id=j, age=18, sex=1, household=1) for j in 0:10]
        h = Household(id=1, individuals=indis, contact_sampling_method=rs)
        
        # Create an empty buffer
        buffer = Vector{Individual}()
        
        # Call the new ! version
        sample_contacts!(buffer, rs, h, 1, indis, Int16(1), true, Xoshiro(42))
        
        @test length(buffer) == 1
        @test buffer[1] isa Individual
        @test buffer[1].id != indis[1].id # Should not sample self
    end
end

@testset "Past Contacts" begin
    # two school years of two classes; each class holds two individuals
    cp = ContactparameterSampling(10)
    inds = [Individual(id=i, sex=1, age=10, schoolclass=div(i - 1, 2) + 1) for i in 1:8]
    scs = [SchoolClass(id=c, individuals=inds[2c-1:2c], contained=div(c - 1, 2) + 1, contact_sampling_method=cp) for c in 1:4]
    sys = [SchoolYear(id=y, contains=[2y - 1, 2y], contained=1, contact_sampling_method=cp) for y in 1:2]
    sc = SettingsContainer()
    add_types!(sc, [SchoolClass, SchoolYear])
    foreach(x -> add!(sc, x), scs)
    foreach(x -> add!(sc, x), sys)
    sim = Simulation()
    sim.population = Population(inds)
    sim.settings = sc

    keep_all = GEMS.ContactFilterFn((s, t) -> true)

    # a container type draws from the whole school year, never the index or the other year
    latest = GEMS._sample_past_contacts(inds[1], sim, DataType[SchoolYear], Int16(1), Int16(3), keep_all)
    @test !isempty(latest)
    @test all(in(Int32(2):Int32(4)), keys(latest))
    @test all(t -> 1 <= t <= 3, values(latest))

    # a leaf type draws from the class only; a missing membership is skipped
    latest = GEMS._sample_past_contacts(inds[1], sim, DataType[SchoolClass, Household], Int16(1), Int16(3), keep_all)
    @test collect(keys(latest)) == Int32[2]
    @test latest[Int32(2)] == Int16(3)

    # the filter skips settings at ticks it rejects
    latest = GEMS._sample_past_contacts(inds[1], sim, DataType[SchoolClass], Int16(1), Int16(3),
        GEMS.ContactFilterFn((s, t) -> t != 3))
    @test latest[Int32(2)] == Int16(2)

    latest = GEMS._sample_past_contacts(inds[1], sim, DataType[SchoolClass, SchoolYear], Int16(1), Int16(3),
        GEMS.ContactFilterFn((s, t) -> !(s isa SchoolClass)))
    @test all(in(Int32(2):Int32(4)), keys(latest))
end

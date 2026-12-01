@IsTest
private class AdaptiveChunkCalculatorModelTest {
  private static final Integer KNOWN_MAX_CHUNK_SIZE = 5;
  private static final Integer CPU_ENOUGH_FOR_ELEVEN_ITEMS = 11;
  private static final Integer ELEVEN_ITEMS = 11;

  @IsTest
  private static void givenDefaultCalculator_whenGetMaxPossibleWithKnownModel_thenUsesRealLimits() {
    // Arrange
    final JobDescription__c job = aCpuJob(1, 1, 1).build();
    final AdaptiveChunkCalculator sut = new AdaptiveChunkCalculator();

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.isTrue(result >= 1, 'The real limit service must report room for at least one item');
  }

  @IsTest
  private static void givenMaxChunkSizeOne_whenGetMaxPossible_thenModelChunk() {
    // Arrange
    final JobDescription__c job = aCpuJob(1, 1, 1).withMaxChunkSize(1).build();
    final AdaptiveChunkCalculator sut = aCalculatorWithCpu(CPU_ENOUGH_FOR_ELEVEN_ITEMS);

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.areEqual(ELEVEN_ITEMS, result, 'A max chunk size of one is a known model, not a cold start');
  }

  @IsTest
  private static void givenBaseOfOne_whenGetMaxPossible_thenDimensionCounts() {
    // Arrange
    final JobDescription__c job = aCpuJob(1, 1, 1).build();
    final AdaptiveChunkCalculator sut = aCalculatorWithCpu(CPU_ENOUGH_FOR_ELEVEN_ITEMS);

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.areEqual(ELEVEN_ITEMS, result, 'A base of one is a known base consumption');
  }

  @IsTest
  private static void givenZeroPerItem_whenGetMaxPossible_thenBaseUsedAsPerItem() {
    // Arrange
    final JobDescription__c job = aCpuJob(2, 0, 1).build();
    final AdaptiveChunkCalculator sut = aCalculatorWithCpu(12);

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.areEqual(6, result, 'An unknown per-item consumption falls back to the base: 10 / 2 + 1');
  }

  @IsTest
  private static void givenPerItemOfOne_whenGetMaxPossible_thenPerItemUsed() {
    // Arrange
    final JobDescription__c job = aCpuJob(2, 1, 1).build();
    final AdaptiveChunkCalculator sut = aCalculatorWithCpu(12);

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.areEqual(ELEVEN_ITEMS, result, 'A per-item consumption of one is used as is: 10 / 1 + 1');
  }

  @IsTest
  private static void givenAvailableEqualToBase_whenGetMaxPossible_thenZero() {
    // Arrange
    final JobDescription__c job = aCpuJob(2, 1, 1).build();
    final AdaptiveChunkCalculator sut = aCalculatorWithCpu(2);

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.areEqual(0, result, 'No usable capacity above the base means no item');
  }

  @IsTest
  private static void givenOneUsableUnit_whenGetMaxPossible_thenTwo() {
    // Arrange
    final JobDescription__c job = aCpuJob(2, 1, 1).build();
    final AdaptiveChunkCalculator sut = aCalculatorWithCpu(3);

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.areEqual(2, result, 'One usable unit still counts: 1 / 1 + 1');
  }

  @IsTest
  private static void givenFirstDimensionAtOneItem_whenGetMaxPossible_thenStopsBeforeAZeroDimension() {
    // Arrange
    final JobDescription__c job = aCpuJob(100, 10, 0).withConsumption(JobDescription__c.HeapSizeBaseConsumption__c, 10).build();
    final AdaptiveChunkCalculator sut = aCalculator(ApexJobTestFixture.aLimitsUsage().withCpuTime(500).withHeapSize(5).build());

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.areEqual(1, result, 'A dimension at one item is the most limiting: the later dimensions are not read');
  }

  @IsTest
  private static void givenFirstDimensionAtTwoItems_whenGetMaxPossible_thenSecondDimensionStillLimits() {
    // Arrange
    final JobDescription__c job = aCpuJob(100, 10, 0.025)
      .withConsumption(JobDescription__c.HeapSizeBaseConsumption__c, 10)
      .withConsumption(JobDescription__c.HeapSizePerItemConsumption__c, 1)
      .withConsumption(JobDescription__c.HeapSizeSafety__c, 0.5)
      .build();
    final AdaptiveChunkCalculator sut = aCalculator(ApexJobTestFixture.aLimitsUsage().withCpuTime(500).withHeapSize(11).build());

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.areEqual(1, result, 'Two items on the first dimension do not stop the scan: heap allows 1.5');
  }

  @IsTest
  private static void givenTwoKnownDimensions_whenGetMaxPossible_thenSmallestWins() {
    // Arrange
    final JobDescription__c job = aCpuJob(100, 10, 0.225)
      .withConsumption(JobDescription__c.HeapSizeBaseConsumption__c, 10)
      .withConsumption(JobDescription__c.HeapSizePerItemConsumption__c, 1)
      .withConsumption(JobDescription__c.HeapSizeSafety__c, 1)
      .build();
    final AdaptiveChunkCalculator sut = aCalculator(ApexJobTestFixture.aLimitsUsage().withCpuTime(500).withHeapSize(14).build());

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.areEqual(5, result, 'The most restrictive dimension wins: cpu allows 10, heap allows 5');
  }

  @IsTest
  private static void givenNoKnownDimension_whenGetMaxPossible_thenZero() {
    // Arrange
    final JobDescription__c job = ApexJobTestFixture.aJobDescription().withMaxChunkSize(KNOWN_MAX_CHUNK_SIZE).build();
    final AdaptiveChunkCalculator sut = aCalculatorWithCpu(CPU_ENOUGH_FOR_ELEVEN_ITEMS);

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.areEqual(0, result, 'Without any known base consumption no chunk can be sized');
  }

  @IsTest
  private static void givenSmallestFailingChunkOne_whenGetMaxPossible_thenNotCapped() {
    // Arrange
    final JobDescription__c job = aCpuJob(1, 1, 1).withSmallestFailingChunk(1).build();
    final AdaptiveChunkCalculator sut = aCalculatorWithCpu(CPU_ENOUGH_FOR_ELEVEN_ITEMS);

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.areEqual(ELEVEN_ITEMS, result, 'A smallest failing chunk of one is the floor, not a cap');
  }

  @IsTest
  private static void givenSmallestFailingChunkTwo_whenGetMaxPossible_thenOne() {
    // Arrange
    final JobDescription__c job = aCpuJob(1, 1, 1).withSmallestFailingChunk(2).build();
    final AdaptiveChunkCalculator sut = aCalculatorWithCpu(CPU_ENOUGH_FOR_ELEVEN_ITEMS);

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.areEqual(1, result, 'The chunk stays below the smallest failing chunk');
  }

  @IsTest
  private static void givenSmallestFailingChunkAboveModel_whenGetMaxPossible_thenModelChunk() {
    // Arrange
    final JobDescription__c job = aCpuJob(1, 1, 1).withSmallestFailingChunk(20).build();
    final AdaptiveChunkCalculator sut = aCalculatorWithCpu(CPU_ENOUGH_FOR_ELEVEN_ITEMS);

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.areEqual(ELEVEN_ITEMS, result, 'A smallest failing chunk above the model does not change it');
  }

  @IsTest
  private static void givenNoRateLimit_whenGetMaxPossible_thenModelChunkNotCappedToOne() {
    // Arrange
    final JobDescription__c job = aCpuJob(1, 1, 1).withMaxExecutionsPerMinute(null).build();
    final AdaptiveChunkCalculator sut = aCalculatorWithCpu(CPU_ENOUGH_FOR_ELEVEN_ITEMS);

    // Act
    final Integer result = sut.getMaxPossible(job);

    // Assert
    Assert.areEqual(ELEVEN_ITEMS, result, 'An unset rate limit is no rate limit');
  }

  private static ApexJobTestFixture.JobDescriptionBuilder aCpuJob(final Decimal base, final Decimal perItem, final Decimal safety) {
    return ApexJobTestFixture.aJobDescription()
      .withMaxChunkSize(KNOWN_MAX_CHUNK_SIZE)
      .withConsumption(JobDescription__c.CpuTimeBaseConsumption__c, base)
      .withConsumption(JobDescription__c.CpuTimePerItemConsumption__c, perItem)
      .withConsumption(JobDescription__c.CpuTimeSafety__c, safety);
  }

  private static AdaptiveChunkCalculator aCalculatorWithCpu(final Integer availableCpu) {
    return aCalculator(ApexJobTestFixture.aLimitsUsage().withCpuTime(availableCpu).build());
  }

  private static AdaptiveChunkCalculator aCalculator(final LimitsUsage available) {
    final Mock limitServiceMock = Mock.forType(LimitService.class);
    limitServiceMock.spyOn('getAvailableLimits').returns(available);
    return new AdaptiveChunkCalculator((LimitService) limitServiceMock.stub);
  }
}

@IsTest
private class AdaptiveConsumptionLearnerModelTest {
  private static final Integer SINGLE_ITEM_CHUNK = 1;
  private static final Integer THREE_ITEM_CHUNK = 3;
  private static final Integer FOUR_ITEM_CHUNK = 4;
  private static final Decimal HALF_RATE = 0.5;
  private static final Decimal TIGHT_THRESHOLD = 0.1;
  private static final Integer HIGH_RESET_COUNT = 5;

  @IsTest
  private static void givenUnknownPerItem_whenAdjustFromFailure_thenPerItemLearnedFromChunkAndChunkRecorded() {
    // Arrange
    final JobDescription__c job = baseJob().withConsumption(JobDescription__c.QueriesBaseConsumption__c, 1).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromFailure(ApexJobTestFixture.aLimitsUsage().withQueries(7).build(), THREE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(3, job.QueriesPerItemConsumption__c, 'Per-item should spread the usage above base over the items beyond the first');
    Assert.areEqual(THREE_ITEM_CHUNK, job.SmallestFailingChunk__c, 'The failing chunk should be recorded as it was given');
  }

  @IsTest
  private static void givenTwoDimensionsWithKnownBase_whenAdjustFromSuccess_thenEveryDimensionLearnedFromTheSameChunk() {
    // Arrange
    final JobDescription__c job = baseJob().withConsumption(JobDescription__c.CpuTimeBaseConsumption__c, 1).withConsumption(JobDescription__c.HeapSizeBaseConsumption__c, 1).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromSuccess(ApexJobTestFixture.aLimitsUsage().withCpuTime(7).withHeapSize(7).build(), THREE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(3, job.CpuTimePerItemConsumption__c, 'First dimension should divide by the items beyond the first');
    Assert.areEqual(3, job.HeapSizePerItemConsumption__c, 'Later dimensions should see the same chunk size');
  }

  @IsTest
  private static void givenStreakOfOne_whenAdjustFromSuccess_thenEveryDimensionSafetyRaisedByOneStep() {
    // Arrange
    final JobDescription__c job = baseJob().withSuccessStreak(1).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromSuccess(ApexJobTestFixture.aLimitsUsage().build(), SINGLE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(0.79, job.CpuTimeSafety__c, 'First dimension should be raised by one step');
    Assert.areEqual(0.79, job.HeapSizeSafety__c, 'Later dimensions should be raised by the same step');
  }

  @IsTest
  private static void givenBaseKnownAndNoCooldown_whenAdjustFromSuccess_thenBaseBlendedTowardsUsage() {
    // Arrange
    final JobDescription__c job = baseJob().withKillCooldownCount(0).withLearningRate(HALF_RATE).withConsumption(JobDescription__c.QueriesBaseConsumption__c, 10).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromSuccess(ApexJobTestFixture.aLimitsUsage().withQueries(12).build(), SINGLE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(11, job.QueriesBaseConsumption__c, 'Base should move half way to the observed usage');
  }

  @IsTest
  private static void givenBaseKnownAndCooldown_whenAdjustFromSuccess_thenBaseTakesHigherUsage() {
    // Arrange
    final JobDescription__c job = baseJob().withKillCooldownCount(HIGH_RESET_COUNT).withLearningRate(HALF_RATE).withConsumption(JobDescription__c.QueriesBaseConsumption__c, 10).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromSuccess(ApexJobTestFixture.aLimitsUsage().withQueries(12).build(), SINGLE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(12, job.QueriesBaseConsumption__c, 'Base should jump to the observed usage during the cooldown');
  }

  @IsTest
  private static void givenSmallPerItemShiftOverTwoItems_whenAdjustFromSuccess_thenVariationNotCounted() {
    // Arrange
    final JobDescription__c job = perItemJob(1).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromSuccess(ApexJobTestFixture.aLimitsUsage().withQueries(4).build(), THREE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(0, job.ConsecutiveVariationCount__c, 'A shift below the noise floor over two items should not count');
    Assert.areEqual(1.15, job.QueriesPerItemConsumption__c, 'Per-item should be blended');
  }

  @IsTest
  private static void givenPerItemShiftAboveNoiseFloorOverThreeItems_whenAdjustFromSuccess_thenVariationCounted() {
    // Arrange
    final JobDescription__c job = perItemJob(0.5).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromSuccess(ApexJobTestFixture.aLimitsUsage().withQueries(5).build(), FOUR_ITEM_CHUNK);

    // Assert
    Assert.areEqual(1, job.ConsecutiveVariationCount__c, 'A shift above the noise floor over three items should count');
  }

  private static ApexJobTestFixture.JobDescriptionBuilder baseJob() {
    return ApexJobTestFixture.aJobDescription().withSuccessStreak(0).withConsecutiveFailures(0);
  }

  private static ApexJobTestFixture.JobDescriptionBuilder perItemJob(final Decimal base) {
    return baseJob()
      .withKillCooldownCount(0)
      .withVariationResetThreshold(TIGHT_THRESHOLD)
      .withVariationResetCount(HIGH_RESET_COUNT)
      .withConsumption(JobDescription__c.QueriesBaseConsumption__c, base)
      .withConsumption(JobDescription__c.QueriesPerItemConsumption__c, 1);
  }
}

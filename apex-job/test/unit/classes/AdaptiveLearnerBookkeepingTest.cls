@IsTest
private class AdaptiveLearnerBookkeepingTest {
  private static final Datetime KILLED_AT = Datetime.newInstanceGmt(2026, 1, 1, 12, 0, 0);
  private static final Integer SINGLE_ITEM_CHUNK = 1;
  private static final Integer MULTI_ITEM_CHUNK = 5;
  private static final Decimal COLD_SAFETY = 0.74;
  private static final Decimal SAFETY_STEP = 0.05;
  private static final Decimal MAX_SAFETY = 0.98;

  @IsTest
  private static void givenStreakOfOneAndSafetyNearCeiling_whenAdjustFromSuccess_thenSafetyCappedAtCeiling() {
    // Arrange
    final JobDescription__c job = jobWith(1, 0).withConsumption(JobDescription__c.CpuTimeSafety__c, 0.95).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromSuccess(idleUsage(), SINGLE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(MAX_SAFETY, job.CpuTimeSafety__c, 'Safety should stop at the ceiling');
  }

  @IsTest
  private static void givenStreakOfOne_whenAdjustFromSuccess_thenSafetyRaisedByOneStep() {
    // Arrange
    final JobDescription__c job = jobWith(1, 0).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromSuccess(idleUsage(), SINGLE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(COLD_SAFETY + SAFETY_STEP, job.CpuTimeSafety__c, 'Second success in a row should raise safety');
  }

  @IsTest
  private static void givenStreakOfZero_whenAdjustFromSuccess_thenSafetyUnchanged() {
    // Arrange
    final JobDescription__c job = jobWith(0, 0).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromSuccess(idleUsage(), SINGLE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(COLD_SAFETY, job.CpuTimeSafety__c, 'First success should leave safety alone');
  }

  @IsTest
  private static void givenNoFailureYet_whenAdjustFromFailure_thenSafetyUnchanged() {
    // Arrange
    final JobDescription__c job = jobWith(0, 0).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromFailure(idleUsage(), SINGLE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(COLD_SAFETY, job.CpuTimeSafety__c, 'First failure should leave safety alone');
  }

  @IsTest
  private static void givenOneFailure_whenAdjustFromFailure_thenSafetyLoweredByOneStep() {
    // Arrange
    final JobDescription__c job = jobWith(0, 1).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromFailure(idleUsage(), SINGLE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(COLD_SAFETY - SAFETY_STEP, job.CpuTimeSafety__c, 'Second failure in a row should lower safety');
  }

  @IsTest
  private static void givenSafetyOneStepAboveFloor_whenAdjustFromFailure_thenSafetyKeptAtFloor() {
    // Arrange
    final JobDescription__c job = jobWith(0, 1).withConsumption(JobDescription__c.CpuTimeSafety__c, 0.55).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromFailure(idleUsage(), SINGLE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(0.5, job.CpuTimeSafety__c, 'Safety exactly at the floor should not reset the model');
  }

  @IsTest
  private static void givenSafetyOneStepAboveFloor_whenAdjustFromKill_thenSafetyKeptAtFloorAndBaseInflated() {
    // Arrange
    final JobDescription__c job = jobWith(0, 0)
      .withMaxChunkSize(10)
      .withConsumption(JobDescription__c.CpuTimeBaseConsumption__c, 100)
      .withConsumption(JobDescription__c.CpuTimeSafety__c, 0.55)
      .build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromKill(MULTI_ITEM_CHUNK, KILLED_AT);

    // Assert
    Assert.areEqual(0.5, job.CpuTimeSafety__c, 'Kill should store the lowered safety, not reset it at the floor');
    Assert.areEqual(110, job.CpuTimeBaseConsumption__c, 'Kill should inflate the base');
  }

  @IsTest
  private static void givenFloorKill_whenAdjustFromKill_thenStreakResetToZero() {
    // Arrange
    final JobDescription__c job = jobWith(3, 0).withMaxChunkSize(0).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromKill(SINGLE_ITEM_CHUNK, KILLED_AT);

    // Assert
    Assert.areEqual(0, job.SuccessStreak__c, 'Reset should zero the streak');
  }

  @IsTest
  private static void givenStreakAndNoFailure_whenAdjustFromFailure_thenFailureCountedOnceAndStreakCleared() {
    // Arrange
    final JobDescription__c job = jobWith(3, 0).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromFailure(idleUsage(), SINGLE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(1, job.ConsecutiveFailures__c, 'Failure should be counted once');
    Assert.areEqual(0, job.SuccessStreak__c, 'Failure should clear the streak');
  }

  @IsTest
  private static void givenFailuresAndStreak_whenAdjustFromSuccess_thenCountersUpdated() {
    // Arrange
    final JobDescription__c job = jobWith(2, 3).withSmallestFailingChunk(7).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromSuccess(idleUsage(), SINGLE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(0, job.ConsecutiveFailures__c, 'Success should clear the failures');
    Assert.areEqual(3, job.SuccessStreak__c, 'Success should extend the streak by one');
    Assert.areEqual(0, job.SmallestFailingChunk__c, 'Success should forget the failing chunk');
  }

  @IsTest
  private static void givenNoStreakAndCooldownOfOne_whenAdjustFromFailure_thenCooldownKeepsHigherBase() {
    // Arrange
    final JobDescription__c job = jobWith(null, 0).withKillCooldownCount(1).withLearningRate(0.5).withConsumption(JobDescription__c.QueriesBaseConsumption__c, 10).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromFailure(ApexJobTestFixture.aLimitsUsage().withQueries(11).build(), SINGLE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(11, job.QueriesBaseConsumption__c, 'A missing streak counts as zero, inside the cooldown');
  }

  @IsTest
  private static void givenNoStreakAndNoCooldown_whenAdjustFromFailure_thenBaseBlended() {
    // Arrange
    final JobDescription__c job = jobWith(null, 0).withKillCooldownCount(0).withLearningRate(0.5).withConsumption(JobDescription__c.QueriesBaseConsumption__c, 10).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromFailure(ApexJobTestFixture.aLimitsUsage().withQueries(11).build(), SINGLE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(10.5, job.QueriesBaseConsumption__c, 'A missing streak counts as zero, outside an empty cooldown');
  }

  @IsTest
  private static void givenNoVariationCountYet_whenSignificantVariation_thenCountStartsAtOne() {
    // Arrange
    final JobDescription__c job = jobWith(0, 0).withConsecutiveVariationCount(null).withVariationResetCount(5).withConsumption(JobDescription__c.QueriesBaseConsumption__c, 10).build();
    final AdaptiveConsumptionLearner sut = new AdaptiveConsumptionLearner(job);

    // Act
    sut.adjustFromSuccess(ApexJobTestFixture.aLimitsUsage().withQueries(20).build(), SINGLE_ITEM_CHUNK);

    // Assert
    Assert.areEqual(1, job.ConsecutiveVariationCount__c, 'A missing count should start from zero');
  }

  private static ApexJobTestFixture.JobDescriptionBuilder jobWith(final Integer streak, final Integer failures) {
    return ApexJobTestFixture.aJobDescription().withSuccessStreak(streak).withConsecutiveFailures(failures);
  }

  private static LimitsUsage idleUsage() {
    return ApexJobTestFixture.aLimitsUsage().build();
  }
}

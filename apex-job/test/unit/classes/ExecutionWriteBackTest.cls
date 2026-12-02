@IsTest
private class ExecutionWriteBackTest {
  private static final Datetime BACKOFF_END = Datetime.newInstanceGmt(2026, 1, 15, 10, 35, 0);

  @IsTest
  static void givenEqualLearnedFields_whenIsChanged_thenFalse() {
    // Arrange
    final List<JobDescription__c> twins = twinRows();
    final ExecutionWriteBack sut = buildSut(twins[0], twins[1]);

    // Act
    final Boolean result = sut.isChanged();

    // Assert
    Assert.isFalse(result, 'Should not be changed when every learning field is equal');
  }

  @IsTest
  static void givenNoStoredRow_whenIsChanged_thenTrue() {
    // Arrange
    final ExecutionWriteBack sut = buildSut(twinRows()[0], null);

    // Act
    final Boolean result = sut.isChanged();

    // Assert
    Assert.isTrue(result, 'Should be changed when the description no longer exists');
  }

  @IsTest
  static void givenMaxChunkSizeDiffers_whenIsChanged_thenTrue() {
    // Arrange
    final List<JobDescription__c> twins = twinRows();
    twins[1].MaxChunkSize__c = -1;
    final ExecutionWriteBack sut = buildSut(twins[0], twins[1]);

    // Act
    final Boolean result = sut.isChanged();

    // Assert
    Assert.isTrue(result, 'Should be changed when the chunk size was reset after selection');
  }

  @IsTest
  static void givenModelFieldDiffers_whenIsChanged_thenTrue() {
    // Arrange
    final List<JobDescription__c> twins = twinRows();
    twins[1].CpuTimeBaseConsumption__c = 120;
    final ExecutionWriteBack sut = buildSut(twins[0], twins[1]);

    // Act
    final Boolean result = sut.isChanged();

    // Assert
    Assert.isTrue(result, 'Should be changed when a consumption model field differs');
  }

  @IsTest
  static void givenKillBackoffDiffers_whenIsChanged_thenTrue() {
    // Arrange
    final List<JobDescription__c> twins = twinRows();
    twins[1].KillBackoffUntil__c = BACKOFF_END;
    final ExecutionWriteBack sut = buildSut(twins[0], twins[1]);

    // Act
    final Boolean result = sut.isChanged();

    // Assert
    Assert.isTrue(result, 'Should be changed when the kill backoff differs');
  }

  @IsTest
  static void givenOnlyNonLearnedFieldsDiffer_whenIsChanged_thenFalse() {
    // Arrange
    final List<JobDescription__c> twins = twinRows();
    twins[1].Priority__c = 9;
    twins[1].Enabled__c = false;
    twins[1].MaxExecutionsPerMinute__c = 5;
    twins[1].RateLog__c = '1:1;';
    final ExecutionWriteBack sut = buildSut(twins[0], twins[1]);

    // Act
    final Boolean result = sut.isChanged();

    // Assert
    Assert.isFalse(result, 'Should ignore an edit outside the learning group');
  }

  @IsTest
  static void givenLearningAppliedAfterConstruction_whenIsChanged_thenStillFalse() {
    // Arrange
    final List<JobDescription__c> twins = twinRows();
    final ExecutionWriteBack sut = buildSut(twins[0], twins[1]);
    twins[0].SuccessStreak__c = 1;

    // Act
    final Boolean result = sut.isChanged();

    // Assert
    Assert.isFalse(result, 'Should compare the selection as captured at construction');
  }

  @IsTest
  static void givenNoStoredRow_whenOutcomeRows_thenEmpty() {
    // Arrange
    final ExecutionWriteBack sut = buildSut(twinRows()[0], null);

    // Act
    final List<JobDescription__c> result = sut.outcomeRows();

    // Assert
    Assert.isTrue(result.isEmpty(), 'Should write no outcome to a deleted description');
  }

  @IsTest
  static void givenStoredRow_whenOutcomeTarget_thenStoredRow() {
    // Arrange
    final List<JobDescription__c> twins = twinRows();
    final ExecutionWriteBack sut = buildSut(twins[0], twins[1]);

    // Act
    final JobDescription__c result = sut.outcomeTarget();

    // Assert
    Assert.isTrue(result === twins[1], 'Should target the re-read row');
  }

  @IsTest
  static void givenSelectedWithOperatorFields_whenLearnedRows_thenCarriesNoOperatorField() {
    // Arrange
    final List<JobDescription__c> twins = twinRows();
    twins[0].Enabled__c = false;
    twins[0].Priority__c = 9;
    twins[0].MaxExecutionsPerMinute__c = 5;
    final ExecutionWriteBack sut = buildSut(twins[0], twins[1]);

    // Act
    final List<JobDescription__c> result = sut.learnedRows();

    // Assert
    Assert.areEqual(1, result.size(), 'Should write one learned row');
    final Set<String> written = result[0].getPopulatedFieldsAsMap().keySet();
    Assert.isFalse(written.contains('Enabled__c') || written.contains('Priority__c') || written.contains('MaxExecutionsPerMinute__c'), 'Should never write an operator field');
  }

  @IsTest
  static void givenNoStoredRow_whenLearnedRows_thenEmpty() {
    // Arrange
    final ExecutionWriteBack sut = buildSut(twinRows()[0], null);

    // Act
    final List<JobDescription__c> result = sut.learnedRows();

    // Assert
    Assert.isTrue(result.isEmpty(), 'Should write no learning to a deleted description');
  }

  @IsTest
  static void givenRequestWithOnlyStatusSet_whenRequestRows_thenLeavesOtherFieldsUnset() {
    // Arrange
    final JobRequest__c request = new JobRequest__c(Id = TestDataFactory.generateUniqueFakeId(JobRequest__c.SObjectType), Status__c = ApexJobStatus.SUCCESS.name());
    final List<JobDescription__c> twins = twinRows();
    final ExecutionWriteBack sut = buildSutFor(request, twins[0], twins[1]);

    // Act
    final List<JobRequest__c> result = sut.requestRows();

    // Assert
    Assert.areEqual(1, result.size(), 'Should write one row per executed request');
    Assert.isTrue(result[0].isSet('Status__c'), 'Should carry the status that was set');
    Assert.isFalse(result[0].isSet('WaitTime__c'), 'Should not write a field the request never set');
    Assert.isFalse(result[0].isSet('LastExecutionMessage__c'), 'Should not blank a column the request never set');
  }

  @IsTest
  static void givenStagedRequest_whenRequestRows_thenContainsStatusTimingAndTrace() {
    // Arrange
    final JobRequest__c request = new JobRequest__c(
      Id = TestDataFactory.generateUniqueFakeId(JobRequest__c.SObjectType),
      Status__c = ApexJobStatus.SUCCESS.name(),
      LastExecutionMessage__c = 'done',
      NextExecutionDateTime__c = BACKOFF_END,
      AttemptNumber__c = 1,
      LastSelectionDateTime__c = BACKOFF_END,
      LastExecutionDateTime__c = BACKOFF_END,
      WaitTime__c = 1,
      ChunkRunTime__c = 2,
      UnitRunTime__c = 3,
      ProcessingTime__c = 4,
      JobIds__c = 'queued-job-ids'
    );
    final List<JobDescription__c> twins = twinRows();
    final ExecutionWriteBack sut = buildSutFor(request, twins[0], twins[1]);

    // Act
    final List<JobRequest__c> result = sut.requestRows();

    // Assert
    final Set<String> mustHave = new Set<String>{
      'Status__c',
      'LastExecutionMessage__c',
      'NextExecutionDateTime__c',
      'AttemptNumber__c',
      'LastSelectionDateTime__c',
      'LastExecutionDateTime__c',
      'WaitTime__c',
      'ChunkRunTime__c',
      'UnitRunTime__c',
      'ProcessingTime__c',
      'JobIds__c'
    };
    Assert.areEqual(1, result.size(), 'Should write one row per executed request');
    Assert.isTrue(result[0].getPopulatedFieldsAsMap().keySet().containsAll(mustHave), 'Should carry the status, timing and trace fields');
  }

  @IsTest
  static void givenStoredRowWithRate_whenOutcomeRows_thenContainsTimingAndRateFields() {
    // Arrange
    final List<JobDescription__c> twins = twinRows();
    twins[1].LastExecutionDateTime__c = BACKOFF_END;
    twins[1].RateLog__c = '1:1;';
    twins[1].RateBlockedUntil__c = BACKOFF_END;
    twins[1].ExecutionsInCurrentWindow__c = 1;
    final ExecutionWriteBack sut = buildSut(twins[0], twins[1]);

    // Act
    final List<JobDescription__c> result = sut.outcomeRows();

    // Assert
    final Set<String> mustHave = new Set<String>{ 'LastExecutionDateTime__c', 'RateLog__c', 'RateBlockedUntil__c', 'ExecutionsInCurrentWindow__c' };
    Assert.areEqual(1, result.size(), 'Should write one outcome row');
    Assert.isTrue(result[0].getPopulatedFieldsAsMap().keySet().containsAll(mustHave), 'Should carry the timing and rate fields');
  }

  @IsTest
  static void givenLearningFieldNames_whenListed_thenContainsEveryConsumptionModelFieldAndCounters() {
    // Arrange
    final Set<String> mustHave = new Set<String>{
      'MaxChunkSize__c',
      'ConsecutiveFailures__c',
      'SuccessStreak__c',
      'SmallestFailingChunk__c',
      'ConsecutiveVariationCount__c',
      'KillBackoffUntil__c',
      'CpuTimeBaseConsumption__c',
      'CpuTimePerItemConsumption__c',
      'CpuTimeSafety__c',
      'QueueableJobsBaseConsumption__c',
      'QueueableJobsPerItemConsumption__c',
      'QueueableJobsSafety__c'
    };

    // Act
    final Set<String> result = new Set<String>(ExecutionWriteBack.learningFieldNames());

    // Assert
    Assert.isTrue(result.containsAll(mustHave), 'Should list the counters and the named model fields');
    for (ConsumptionModel model : ConsumptionModel.asList()) {
      Assert.isTrue(result.containsAll(new Set<String>{ model.base, model.perItem, model.safety }), 'Should list every field of the ' + model.dimension + ' model');
    }
  }

  private static List<JobDescription__c> twinRows() {
    final Id descriptionId = TestDataFactory.generateUniqueFakeId(JobDescription__c.SObjectType);
    final List<JobDescription__c> rows = new List<JobDescription__c>();
    for (Integer i = 0; i < 2; i++) {
      rows.add(
        new JobDescription__c(
          Id = descriptionId,
          MaxChunkSize__c = 10,
          ConsecutiveFailures__c = 0,
          SuccessStreak__c = 0,
          SmallestFailingChunk__c = null,
          ConsecutiveVariationCount__c = 0,
          KillBackoffUntil__c = null,
          CpuTimeBaseConsumption__c = 100
        )
      );
    }
    return rows;
  }

  private static ExecutionWriteBack buildSut(final JobDescription__c selected, final JobDescription__c stored) {
    final JobRequest__c request = new JobRequest__c(Id = TestDataFactory.generateUniqueFakeId(JobRequest__c.SObjectType));
    return buildSutFor(request, selected, stored);
  }

  private static ExecutionWriteBack buildSutFor(final JobRequest__c request, final JobDescription__c selected, final JobDescription__c stored) {
    final ApexJobTestMock mocks = new ApexJobTestMock();
    request.JobDescription__r = selected;
    final JobExecuted executed = new JobExecuted(mocks.factoryStub, new JobExecutable(mocks.factoryStub, new List<JobRequest__c>{ request }), new ApexJobResult(ApexJobStatus.SUCCESS));
    return new ExecutionWriteBack(executed, stored);
  }
}

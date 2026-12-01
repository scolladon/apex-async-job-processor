@IsTest
private class ApexJobWatcherTest {
  @IsTest
  static void givenSystemDisabled_whenExecute_thenCallsEnqueue() {
    // Arrange
    ApexJobTestMock mocks = new ApexJobTestMock();
    final ApexJobWatcher sut = new ApexJobWatcher(mocks.factoryStub);

    // Act
    Test.startTest();
    sut.execute(null);
    Test.stopTest();

    // Assert
    Expect.that(mocks.enqueueSpy).hasBeenCalled();
  }

  @IsTest
  static void givenSchedule_whenNoExistingJobs_thenSchedulesTwelveJobs() {
    // Act
    ApexJobWatcher.schedule();

    // Assert
    final Integer jobsNumber = [
      SELECT COUNT()
      FROM CronTrigger
      WHERE CronJobDetail.JobType = '7' AND CronJobDetail.Name LIKE 'Async Job Watcher%'
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(12, jobsNumber, 'Exactly 12 scheduled jobs must be created');
  }

  @IsTest
  static void givenScheduleCalledTwice_whenJobsAlreadyScheduled_thenDoesNotDuplicate() {
    // Arrange
    ApexJobWatcher.schedule();

    // Act
    Test.startTest();
    ApexJobWatcher.schedule();
    Test.stopTest();

    // Assert
    final Integer jobsNumber = [
      SELECT COUNT()
      FROM CronTrigger
      WHERE CronJobDetail.JobType = '7' AND CronJobDetail.Name LIKE 'Async Job Watcher%'
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(12, jobsNumber, 'Scheduling twice must not create duplicates');
  }

  @IsTest
  static void givenOneWatcherAlreadyScheduled_whenSchedule_thenSchedulesNothing() {
    // Arrange
    System.schedule('Async Job Watcher solo', '0 0 * ? * * *', new ApexJobWatcher());

    // Act
    ApexJobWatcher.schedule();

    // Assert
    final Integer jobsNumber = [
      SELECT COUNT()
      FROM CronTrigger
      WHERE CronJobDetail.JobType = '7' AND CronJobDetail.Name LIKE 'Async Job Watcher%'
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(1, jobsNumber, 'A single existing watcher must stop the scheduling');
  }

  @IsTest
  static void givenNoWatcher_whenSchedule_thenNamesAndExpressionsFollowTheFiveMinuteGrid() {
    // Arrange
    final Set<String> expectedSuffixes = new Set<String>();
    final Set<String> expectedExpressions = new Set<String>();
    for (Integer minute = 0; minute < 60; minute += 5) {
      expectedSuffixes.add(('0' + minute).right(2));
      expectedExpressions.add('0 ' + minute + ' * ? * * *');
    }

    // Act
    ApexJobWatcher.schedule();

    // Assert
    final Set<String> actualSuffixes = new Set<String>();
    final Set<String> actualExpressions = new Set<String>();
    for (CronTrigger watcher : [
      SELECT CronJobDetail.Name, CronExpression
      FROM CronTrigger
      WHERE CronJobDetail.JobType = '7' AND CronJobDetail.Name LIKE 'Async Job Watcher%'
      WITH SYSTEM_MODE
    ]) {
      final String name = watcher.CronJobDetail.Name;
      Assert.isTrue(Pattern.matches('^Async Job Watcher \\d{2} \\(\\d+\\)$', name), 'Unexpected watcher name ' + name);
      actualSuffixes.add(name.substringAfter('Async Job Watcher ').left(2));
      actualExpressions.add(watcher.CronExpression);
    }
    Assert.areEqual(expectedSuffixes, actualSuffixes, 'Name suffixes must follow the five minute grid');
    Assert.areEqual(expectedExpressions, actualExpressions, 'Cron expressions must follow the five minute grid');
  }

  @IsTest
  static void givenMinimumAccessUser_whenSchedule_thenSchedulesTwelveJobs() {
    // Arrange
    final User minimumAccessUser = TestDataFactory.createMinimumAccessUser();

    // Act
    System.runAs(minimumAccessUser) {
      ApexJobWatcher.schedule();
    }

    // Assert
    final Integer jobsNumber = [
      SELECT COUNT()
      FROM CronTrigger
      WHERE CronJobDetail.JobType = '7' AND CronJobDetail.Name LIKE 'Async Job Watcher%'
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(12, jobsNumber, 'Exactly 12 scheduled jobs must be created');
  }
}

@IsTest
private class JobExecutorFinalizerAttacherImplTest {
  private static Boolean finalizerRan = false;

  private class RecordingFinalizer implements Finalizer {
    public void execute(final FinalizerContext context) {
      Assert.isNotNull(context, 'The finalizer should receive its context');
      finalizerRan = true;
    }
  }

  private class AttachingJob implements Queueable {
    public void execute(final QueueableContext context) {
      final JobExecutorFinalizerAttacher sut = new JobExecutorFinalizerAttacherImpl();
      sut.attach(new RecordingFinalizer());
    }
  }

  @IsTest
  static void givenQueueableAttachingThroughImpl_whenItRuns_thenFinalizerRuns() {
    // Arrange
    final AttachingJob job = new AttachingJob();

    // Act
    Test.startTest();
    System.enqueueJob(job);
    Test.stopTest();

    // Assert
    Assert.isTrue(finalizerRan, 'The attached finalizer should run after the queueable');
  }
}

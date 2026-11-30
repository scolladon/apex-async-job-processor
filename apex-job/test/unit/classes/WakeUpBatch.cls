@IsTest
public class WakeUpBatch implements Database.Batchable<Integer> {
  public Iterable<Integer> start(final Database.BatchableContext context) {
    Assert.isNotNull(context, 'the batch start receives its context');
    return new List<Integer>{ 1 };
  }

  public void execute(final Database.BatchableContext context, final List<Integer> scope) {
    new JobExecutorQueueableSpawner().wakeUp();
  }

  public void finish(final Database.BatchableContext context) {
    Assert.isNotNull(context, 'the batch finish receives its context');
  }
}

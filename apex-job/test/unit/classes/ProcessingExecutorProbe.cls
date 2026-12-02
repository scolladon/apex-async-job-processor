@IsTest
public class ProcessingExecutorProbe implements ApexJob {
  public interface Observer {
    Object observe();
  }

  private static Observer observer;
  private static Object observed;

  public ApexJobResult execute(final ApexJobContext context) {
    observed = observer.observe();
    disableEngine();
    return new ApexJobResult(ApexJobStatus.SUCCESS);
  }

  // the Finalizer would enqueue a continuation, and a test context accepts only one async job
  private static void disableEngine() {
    final ApexJobConfig__c config = ApexJobConfig__c.getOrgDefaults();
    config.Enabled__c = false;
    update as system config;
  }

  public static Object observeWhileProcessing(final Observer anObserver) {
    observer = anObserver;
    observed = null;
    insert as system new ApexJobConfig__c(Enabled__c = true);
    final JobDescription__c description = ApexJobTestFixture.aJobDescription().withProcessorName('ProcessingExecutorProbe').enabled().build();
    insert as system description;
    Test.startTest();
    insert as system ApexJobTestFixture.aJobRequest().withJobDescription(description.Id).ready().withAttemptNumber(0).enabled().build();
    Test.stopTest();
    return observed;
  }
}

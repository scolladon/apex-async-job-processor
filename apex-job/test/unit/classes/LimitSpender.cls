@IsTest
public class LimitSpender {
  public static final String ACCOUNT_NAME = 'Spent Account';
  public static final Integer MIN_CALLOUT_DURATION_IN_MS = 5;
  private static final Integer MAX_SPINS = 5000000;

  public enum Spending {
    QUERY,
    AGGREGATE_QUERY,
    SOSL_QUERY,
    DML,
    QUEUEABLE,
    FUTURE,
    CALLOUT,
    APEX_CURSOR,
    QUERY_LOCATOR,
    EMAIL,
    MOBILE_PUSH
  }

  public static void mockCallouts() {
    Test.setMock(HttpCalloutMock.class, new CalloutMock());
  }

  public static void spendOne(final Spending kind) {
    switch on kind {
      when QUERY {
        Assert.areEqual(1, [SELECT Id FROM Account WITH USER_MODE LIMIT 1].size(), 'the account is expected');
      }
      when AGGREGATE_QUERY {
        Assert.areEqual(1, [SELECT Id, (SELECT Id FROM Contacts) FROM Account WITH USER_MODE LIMIT 1].size(), 'the account is expected');
      }
      when SOSL_QUERY {
        Assert.areEqual(1, [FIND :ACCOUNT_NAME IN NAME FIELDS RETURNING Account(Id LIMIT 1) WITH USER_MODE].size(), 'the search result is expected');
      }
      when DML {
        insert as user new Account(Name = ACCOUNT_NAME);
      }
      when QUEUEABLE {
        System.enqueueJob(new NoopQueueable());
      }
      when FUTURE {
        FutureCallSpender.spend();
      }
      when CALLOUT {
        Assert.areEqual(200, new Http().send(new HttpRequest()).getStatusCode(), 'the mock answers every callout');
      }
      when APEX_CURSOR {
        Assert.areEqual(1, Database.getCursor('SELECT Id FROM Account').fetch(0, 1).size(), 'the account is expected');
      }
      when QUERY_LOCATOR {
        Assert.isNotNull(Database.getQueryLocator('SELECT Id FROM Account'), 'a locator is expected');
      }
      when EMAIL {
        sendEmail();
      }
      when MOBILE_PUSH {
        pushToUnknownApp();
      }
    }
  }

  public static void burnCpuUntil(final Integer targetInMs) {
    Integer spins = 0;
    while (Limits.getCpuTime() < targetInMs && spins < MAX_SPINS) {
      spins++;
    }
  }

  public static void waitForClockToAdvance() {
    final Long startedAt = System.currentTimeMillis();
    Integer spins = 0;
    while (System.currentTimeMillis() - startedAt < MIN_CALLOUT_DURATION_IN_MS && spins < MAX_SPINS) {
      spins++;
    }
  }

  private static void sendEmail() {
    final Messaging.SingleEmailMessage message = new Messaging.SingleEmailMessage();
    message.setToAddresses(new List<String>{ 'spent@example.com' });
    message.setSubject('spent');
    message.setPlainTextBody('spent');
    Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ message });
  }

  // The platform counts the call even though it refuses the unknown connected application.
  private static void pushToUnknownApp() {
    final Messaging.PushNotification push = new Messaging.PushNotification();
    push.setPayload(new Map<String, Object>());
    try {
      push.send('unknown', new Set<String>{ UserInfo.getUserId() });
    } catch (NoAccessException refused) {
      Assert.isNotNull(refused.getMessage(), 'the platform names why it refuses the application');
    }
  }

  private class NoopQueueable implements Queueable {
    public void execute(final QueueableContext context) {
      Assert.isNotNull(context, 'the platform gives a context');
    }
  }

  private class CalloutMock implements HttpCalloutMock {
    public HttpResponse respond(final HttpRequest request) {
      final HttpResponse response = new HttpResponse();
      response.setStatusCode(200);
      return response;
    }
  }
}

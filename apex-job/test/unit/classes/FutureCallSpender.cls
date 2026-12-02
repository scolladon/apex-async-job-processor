@IsTest
public class FutureCallSpender {
  // A future call can only be spent through an @Future method; the limit tests share this one.
  @SuppressWarnings('PMD.AvoidFutureAnnotation')
  @Future
  public static void spend() {
    Assert.isNotNull(UserInfo.getUserId(), 'the future context runs as a user');
  }
}

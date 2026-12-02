public without sharing class BusinessHoursServiceImpl implements BusinessHoursService {
  public Boolean isOutsideBusinessHours() {
    final BusinessHours defaultBusinessHours = [SELECT Id FROM BusinessHours WHERE IsDefault = TRUE AND IsActive = TRUE WITH SYSTEM_MODE];
    return !BusinessHours.isWithin(defaultBusinessHours.Id, Datetime.now());
  }
}

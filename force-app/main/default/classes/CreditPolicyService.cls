public with sharing class CreditPolicyService {
    @TestVisible
    private static Credit_Policy__mdt policy;

    public static String statusFor(Decimal pastDue, Boolean hold, Credit_Policy__mdt rules) {
        return null;
    }

    public static Map<Id, String> recompute(Set<Id> accountIds, Map<Id, Boolean> holds) {
        return new Map<Id, String>();
    }
}

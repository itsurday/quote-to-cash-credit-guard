/**
 * Account queries. `inherited sharing`: a selector has no view of its own on who may see records,
 * so the caller's sharing applies. `WITH USER_MODE` also enforces object and field access.
 */
public inherited sharing class AccountSelector {
    /**
     * The AR customers among the given keys that the running user can see. The match ignores case,
     * like the field.
     */
    public static List<Account> selectByArCustomerIds(Set<String> customerIds) {
        return [
            SELECT AR_Customer_Id__c
            FROM Account
            WHERE AR_Customer_Id__c IN :customerIds
            WITH USER_MODE
        ];
    }

    /** The credit fields of the given accounts, locked until the transaction ends. */
    public static List<Account> lockCreditByIds(Set<Id> accountIds) {
        return [
            SELECT Credit_Hold__c, Credit_Status__c, Past_Due_Amount__c
            FROM Account
            WHERE Id IN :accountIds
            WITH USER_MODE
            FOR UPDATE
        ];
    }

    /** The credit fields and name of one account, or an empty list when the user cannot see it. */
    public static List<Account> selectCreditById(Id accountId) {
        return [
            SELECT Name, AR_Customer_Id__c, Credit_Status__c, Past_Due_Amount__c
            FROM Account
            WHERE Id = :accountId
            WITH USER_MODE
        ];
    }
}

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
}

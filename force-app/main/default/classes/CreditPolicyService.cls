/**
 * Derives the credit status of an account from its past-due invoices, the AR hold flag and
 * `Credit_Policy__mdt`. It always recalculates from the ledger and never adds to the old amount, so
 * running it twice is harmless.
 *
 * `with sharing`: only accounts the caller can see are updated. Any other is reported back.
 */
public with sharing class CreditPolicyService {
    private static final String POLICY_NAME = 'Default';
    private static final String GOOD_STATUS = 'Good';
    private static final String WATCH_STATUS = 'Watch';
    private static final String HOLD_STATUS = 'Hold';

    /** Replaces the deployed policy in tests. */
    @TestVisible
    private static Credit_Policy__mdt policy;

    public class PolicyException extends Exception {
    }

    /**
     * `Hold` when the AR platform holds the account or the past-due amount reaches the hold
     * threshold, `Watch` when it reaches the watch threshold, otherwise `Good`. An account that owes
     * nothing past due is never flagged by the amount.
     */
    public static String statusFor(Decimal pastDue, Boolean hold, Credit_Policy__mdt rules) {
        if (hold) {
            return HOLD_STATUS;
        }
        if (pastDue == null || pastDue <= 0) {
            return GOOD_STATUS;
        }
        if (pastDue >= rules.Hold_Past_Due_Amount__c) {
            return HOLD_STATUS;
        }
        return pastDue >= rules.Watch_Past_Due_Amount__c ? WATCH_STATUS : GOOD_STATUS;
    }

    /**
     * Writes the credit fields of the given accounts where they changed. `holds` carries the new AR
     * hold flag for the accounts that got a hold event; the others keep theirs.
     * Returns the accounts that could not be updated, each with the reason.
     */
    public static Map<Id, String> recompute(Set<Id> accountIds, Map<Id, Boolean> holds) {
        Credit_Policy__mdt rules = currentPolicy();
        List<Account> accounts = AccountSelector.lockCreditByIds(accountIds);
        Map<Id, Decimal> totals = InvoiceSelector.pastDueTotals(accountIds);
        Map<Id, String> failures = new Map<Id, String>();
        for (Id accountId : accountIds) {
            failures.put(accountId, 'NOT_VISIBLE: the account is gone or not shared with the user');
        }
        List<Account> changed = new List<Account>();
        for (Account account : accounts) {
            failures.remove(account.Id);
            Boolean hold = holds.containsKey(account.Id)
                ? holds.get(account.Id)
                : account.Credit_Hold__c;
            Decimal pastDue = totals.containsKey(account.Id) ? totals.get(account.Id) : 0;
            String status = statusFor(pastDue, hold, rules);
            if (
                account.Credit_Hold__c != hold ||
                account.Past_Due_Amount__c != pastDue ||
                account.Credit_Status__c != status
            ) {
                changed.add(
                    new Account(
                        Id = account.Id,
                        Credit_Hold__c = hold,
                        Past_Due_Amount__c = pastDue,
                        Credit_Status__c = status
                    )
                );
            }
        }
        if (!changed.isEmpty()) {
            write(changed, failures);
        }
        return failures;
    }

    private static void write(List<Account> changed, Map<Id, String> failures) {
        List<Database.SaveResult> saved = Database.update(changed, false, AccessLevel.USER_MODE);
        for (Integer i = 0; i < saved.size(); i++) {
            if (!saved[i].isSuccess()) {
                Database.Error error = saved[i].getErrors()[0];
                failures.put(changed[i].Id, error.getStatusCode() + ': ' + error.getMessage());
            }
        }
    }

    private static Credit_Policy__mdt currentPolicy() {
        Credit_Policy__mdt rules = policy != null
            ? policy
            : Credit_Policy__mdt.getInstance(POLICY_NAME);
        if (rules?.Watch_Past_Due_Amount__c == null || rules.Hold_Past_Due_Amount__c == null) {
            throw new PolicyException('Credit_Policy__mdt.' + POLICY_NAME + ' is not complete');
        }
        return rules;
    }
}

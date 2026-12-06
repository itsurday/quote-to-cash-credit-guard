/**
 * The pull side of the outbox (ADR 0023): lists messages that are due and records what the AR system
 * says happened to each one. A failed send waits 1, 2, 4 and 8 minutes; the fifth failure ends in DEAD.
 *
 * `with sharing`: the caller is the integration user. Reads and updates run in user mode, so the
 * `AR_Integration` permission set decides who can use the outbox.
 */
public with sharing class OutboxService {
    public static final Integer MAX_ATTEMPTS = 5;
    public static final Integer MAX_BATCH = 200;
    private static final String SENT = 'SENT';
    private static final String FAILED = 'FAILED';
    private static final String DEAD = 'DEAD';

    /** One line of the acknowledgement body. */
    public class AckItem {
        public String messageKey;
        /** SENT or FAILED. */
        public String result;
        public String error;
    }

    /** The answer for one item. `error` is null when the item was applied. */
    public class AckResult {
        public Integer index;
        public String messageKey;
        /** The status the message has now, null for an unknown key. */
        public String status;
        public String error;
    }

    /** Minutes to wait after the given number of failed attempts: 1, 2, 4, 8. */
    public static Integer backoffMinutes(Integer failedAttempts) {
        return (Integer) Math.pow(2, failedAttempts - 1);
    }

    /** Messages due at `now`, at most `maxRows` (1 to MAX_BATCH). */
    public static List<Outbound_Message__c> pending(Datetime now, Integer maxRows) {
        return OutboxSelector.due(now, Math.min(Math.max(maxRows, 1), MAX_BATCH));
    }

    /** Applies each item. A bad item gets an error in its own result; it never throws. */
    public static List<AckResult> acknowledge(List<AckItem> items, Datetime now) {
        Set<String> keys = new Set<String>();
        for (AckItem item : items) {
            if (item != null && String.isNotBlank(item.messageKey)) {
                keys.add(item.messageKey);
            }
        }
        Map<String, Outbound_Message__c> byKey = new Map<String, Outbound_Message__c>();
        for (Outbound_Message__c message : OutboxSelector.lockByKeys(keys)) {
            byKey.put(message.Message_Key__c, message);
        }
        List<AckResult> results = new List<AckResult>();
        Map<Integer, Outbound_Message__c> changed = new Map<Integer, Outbound_Message__c>();
        Set<String> touched = new Set<String>();
        for (Integer i = 0; i < items.size(); i++) {
            AckResult result = new AckResult();
            result.index = i;
            results.add(result);
            AckItem item = items[i];
            if (item == null || String.isBlank(item.messageKey)) {
                result.error = 'MISSING_MESSAGE_KEY';
                continue;
            }
            result.messageKey = item.messageKey;
            Outbound_Message__c message = byKey.get(item.messageKey);
            if (message == null) {
                result.error = 'UNKNOWN_MESSAGE_KEY';
            } else if (item.result != SENT && item.result != FAILED) {
                result.error = 'INVALID_RESULT';
                result.status = message.Status__c;
            } else if (message.Status__c == DEAD) {
                result.error = 'ALREADY_DEAD';
                result.status = DEAD;
            } else if (message.Status__c == SENT) {
                // A repeated SENT is harmless; a FAILED after SENT must not undo it.
                result.status = SENT;
                result.error = item.result == SENT ? null : 'ALREADY_SENT';
            } else if (!touched.add(item.messageKey)) {
                result.error = 'DUPLICATE_IN_BATCH';
                result.status = message.Status__c;
            } else {
                apply(message, item, now);
                result.status = message.Status__c;
                changed.put(i, message);
            }
        }
        store(changed, results);
        return results;
    }

    private static void apply(Outbound_Message__c message, AckItem item, Datetime now) {
        if (item.result == SENT) {
            message.Status__c = SENT;
            message.Next_Attempt_At__c = null;
            message.Last_Error__c = null;
            return;
        }
        message.Attempts__c = message.Attempts__c + 1;
        message.Last_Error__c = String.isBlank(item.error) ? null : item.error.abbreviate(255);
        if (message.Attempts__c >= MAX_ATTEMPTS) {
            message.Status__c = DEAD;
            message.Next_Attempt_At__c = null;
        } else {
            message.Status__c = FAILED;
            message.Next_Attempt_At__c = now.addMinutes(
                backoffMinutes(message.Attempts__c.intValue())
            );
        }
    }

    // One save for the batch. A row that cannot be saved is reported on its own item.
    private static void store(Map<Integer, Outbound_Message__c> changed, List<AckResult> results) {
        List<Integer> positions = new List<Integer>(changed.keySet());
        List<Outbound_Message__c> rows = new List<Outbound_Message__c>();
        for (Integer position : positions) {
            rows.add(changed.get(position));
        }
        List<Database.SaveResult> saved = Database.update(rows, false, AccessLevel.USER_MODE);
        for (Integer i = 0; i < saved.size(); i++) {
            if (!saved[i].isSuccess()) {
                AckResult result = results[positions[i]];
                result.error = 'SAVE_FAILED: ' + saved[i].getErrors()[0].getMessage();
            }
        }
    }
}

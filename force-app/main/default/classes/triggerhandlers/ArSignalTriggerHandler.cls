/**
 * Handles a delivery of `AR_Signal__e`: hands the event keys to the ledger and decides what happens
 * when that fails. A collision with another transaction is retried by the platform, at most 3 times.
 * Any other failure, or a fourth collision, marks the events FAILED with the reason. Nothing is
 * dropped without a trace.
 *
 * The ledger works on the whole delivery at once, so the checkpoints are set after the work, one per
 * event (ADR 0013).
 *
 * `with sharing`: the subscriber runs as the integration user and sees what that user sees.
 */
public with sharing class ArSignalTriggerHandler {
    private static final Integer MAX_RETRIES = 3;

    @TestVisible
    private static Delivery delivery = new PlatformDelivery();

    // What the platform knows about this delivery. A test cannot set the retry count.
    @TestVisible
    private interface Delivery {
        Integer retries();
        void checkpoint(AR_Signal__e signal);
    }

    private with sharing class PlatformDelivery implements Delivery {
        public Integer retries() {
            return EventBus.TriggerContext.currentContext().retries;
        }

        public void checkpoint(AR_Signal__e signal) {
            EventBus.TriggerContext.currentContext().setResumeCheckpoint(signal.ReplayId);
        }
    }

    /** Applies the events that the signals point to. */
    public static void handle(List<AR_Signal__e> signals) {
        List<String> eventKeys = new List<String>();
        for (AR_Signal__e signal : signals) {
            eventKeys.add(signal.Event_Key__c);
        }
        applyOrFail(eventKeys);
        for (AR_Signal__e signal : signals) {
            delivery.checkpoint(signal);
        }
    }

    private static void applyOrFail(List<String> eventKeys) {
        Savepoint beforeWork = Database.setSavepoint();
        try {
            InvoiceLedgerService.apply(eventKeys);
        } catch (Exception failure) {
            Database.rollback(beforeWork);
            Boolean collision = isCollision(failure);
            if (collision && delivery.retries() < MAX_RETRIES) {
                throw new EventBus.RetryableException(failure.getMessage());
            }
            String code = collision ? 'RETRIES_EXHAUSTED' : 'PROCESSING_ERROR';
            record(eventKeys, code + ': ' + failure.getMessage());
        }
    }

    // If even the reason cannot be written, the events would stay ACCEPTED with no trace. A retry
    // keeps them. After the platform's own limit it puts the trigger in an error state, which an
    // admin sees.
    private static void record(List<String> eventKeys, String reason) {
        try {
            InvoiceLedgerService.fail(eventKeys, reason);
        } catch (Exception stuck) {
            throw new EventBus.RetryableException(
                'FAILURE_NOT_RECORDED: ' + stuck.getMessage() + ' (after ' + reason + ')'
            );
        }
    }

    // A locked query reports "Record Currently Unavailable"; a write reports UNABLE_TO_LOCK_ROW.
    private static Boolean isCollision(Exception failure) {
        String message = failure.getMessage();
        return failure instanceof InvoiceLedgerService.TransientException ||
            message.containsIgnoreCase('UNABLE_TO_LOCK_ROW') ||
            message.containsIgnoreCase('Record Currently Unavailable');
    }
}

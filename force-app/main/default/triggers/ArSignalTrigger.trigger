trigger ArSignalTrigger on AR_Signal__e(after insert) {
    ArSignalTriggerHandler.handle(Trigger.new);
}

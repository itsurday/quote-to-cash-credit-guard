/**
 * GET /services/apexrest/ar/v1/outbox?limit=50 lists the messages that are due.
 * POST /services/apexrest/ar/v1/outbox/ack takes a JSON list of {messageKey, result, error}.
 * Translates HTTP to OutboxService and back; it holds no business rules. `global` because Apex REST
 * requires it. `with sharing`: the call runs with the access of the signed-in integration user, and
 * only `AR_Integration` grants this class.
 */
@RestResource(urlMapping='/ar/v1/outbox/*')
global with sharing class OutboxResource {
    private static final String LIST_PATH = '/ar/v1/outbox';
    private static final String ACK_PATH = '/ar/v1/outbox/ack';
    private static final Integer DEFAULT_LIMIT = 50;

    /** 200 with {"messages": [...]}; 400 for a bad limit; 404 for another path. */
    @HttpGet
    global static void pull() {
        if (RestContext.request.requestURI != LIST_PATH) {
            fail(404, 'NOT_FOUND', 'Get messages from ' + LIST_PATH);
            return;
        }
        Integer maxRows = DEFAULT_LIMIT;
        String raw = RestContext.request.params.get('limit');
        if (raw != null) {
            if (
                !raw.isNumeric() ||
                Integer.valueOf(raw) < 1 ||
                Integer.valueOf(raw) > OutboxService.MAX_BATCH
            ) {
                fail(
                    400,
                    'INVALID_REQUEST',
                    'limit must be a whole number from 1 to ' + OutboxService.MAX_BATCH
                );
                return;
            }
            maxRows = Integer.valueOf(raw);
        }
        List<Object> messages = new List<Object>();
        for (Outbound_Message__c message : OutboxService.pending(Datetime.now(), maxRows)) {
            messages.add(
                new Map<String, Object>{
                    'messageKey' => message.Message_Key__c,
                    'type' => message.Type__c,
                    'attempts' => message.Attempts__c,
                    'payload' => JSON.deserializeUntyped(message.Payload__c)
                }
            );
        }
        respond(200, new Map<String, Object>{ 'messages' => messages });
    }

    /** 200 with one result per item; 400 when the body is not a list of 1 to 200 items. */
    @HttpPost
    global static void acknowledge() {
        if (RestContext.request.requestURI != ACK_PATH) {
            fail(404, 'NOT_FOUND', 'Post acknowledgements to ' + ACK_PATH);
            return;
        }
        List<OutboxService.AckItem> items = readItems(RestContext.request.requestBody);
        if (items == null) {
            fail(
                400,
                'INVALID_REQUEST',
                'The body must be a JSON list of 1 to ' + OutboxService.MAX_BATCH + ' items'
            );
            return;
        }
        respond(
            200,
            new Map<String, Object>{ 'results' => OutboxService.acknowledge(items, Datetime.now()) }
        );
    }

    private static List<OutboxService.AckItem> readItems(Blob body) {
        List<OutboxService.AckItem> items;
        try {
            items = body == null
                ? null
                : (List<OutboxService.AckItem>) JSON.deserialize(
                      body.toString(),
                      List<OutboxService.AckItem>.class
                  );
        } catch (Exception unreadable) {
            return null;
        }
        Boolean fits = items != null && !items.isEmpty() && items.size() <= OutboxService.MAX_BATCH;
        return fits ? items : null;
    }

    private static void fail(Integer status, String code, String message) {
        respond(
            status,
            new Map<String, Object>{
                'error' => new Map<String, Object>{ 'code' => code, 'message' => message }
            }
        );
    }

    private static void respond(Integer status, Map<String, Object> body) {
        RestContext.response.statusCode = status;
        RestContext.response.addHeader('Content-Type', 'application/json');
        RestContext.response.responseBody = Blob.valueOf(JSON.serialize(body, true));
    }
}

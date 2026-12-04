/**
 * POST /services/apexrest/ar/v1/events. Translates HTTP to ArEventIntakeService and back; it holds no
 * business rules. `global` because Apex REST requires it. `with sharing`: the request runs with the
 * record access of the user who signed in.
 */
@RestResource(urlMapping='/ar/v1/*')
global with sharing class ArEventResource {
    private static final String EVENTS_PATH = '/ar/v1/events';

    /**
     * 200 with one result per event; 400 when the body is not a batch; 404 for another path; 503 when
     * the batch could not be stored and must be sent again.
     */
    @HttpPost
    global static void receive() {
        if (RestContext.request.requestURI != EVENTS_PATH) {
            fail(404, 'NOT_FOUND', 'Post events to ' + EVENTS_PATH);
            return;
        }
        List<Object> events = readBatch(RestContext.request.requestBody);
        if (events == null) {
            fail(
                400,
                'INVALID_REQUEST',
                'The body must be {"events": [...]} with 1 to ' +
                    ArEventIntakeService.MAX_EVENTS +
                    ' events'
            );
            return;
        }
        try {
            respond(
                200,
                new Map<String, Object>{ 'results' => ArEventIntakeService.receive(events) }
            );
        } catch (ArEventIntakeService.StorageException failure) {
            // The cause stays in the debug log; the caller only needs to know to retry.
            System.debug(LoggingLevel.ERROR, failure.getMessage());
            fail(503, 'TEMPORARY_FAILURE', 'Nothing was stored. Send the same batch again.');
        }
    }

    /** The events of a well-formed batch, or null. */
    private static List<Object> readBatch(Blob body) {
        Object parsed;
        try {
            parsed = body == null ? null : JSON.deserializeUntyped(body.toString());
        } catch (Exception unreadable) {
            return null;
        }
        if (!(parsed instanceof Map<String, Object>)) {
            return null;
        }
        Map<String, Object> batch = (Map<String, Object>) parsed;
        if (batch.size() != 1 || !(batch.get('events') instanceof List<Object>)) {
            return null;
        }
        List<Object> events = (List<Object>) batch.get('events');
        Boolean fits = !events.isEmpty() && events.size() <= ArEventIntakeService.MAX_EVENTS;
        return fits ? events : null;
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

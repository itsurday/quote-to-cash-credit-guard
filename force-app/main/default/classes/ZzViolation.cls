public without sharing class ZzViolation {
    public static List<SObject> search(String name) {
        return Database.query('SELECT Id FROM Account WHERE Name = \'' + name + '\'');
    }
}

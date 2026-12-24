import io.pingvela.storage.EncryptedHistory;

class StorageSmoke {
    public static void main(String[] args) {
        try (EncryptedHistory db = new EncryptedHistory(args[0],"аккаунт",new byte[32])) {
            String result = db.call("{\"op\":\"put\",\"chat\":\"one\",\"messages\":[{\"id\":\"1\",\"t\":1,\"author\":\"Я\",\"body\":\"Проверка 🌿\"}]}");
            if (!result.contains("\"written\":1")) throw new AssertionError(result);
        }
    }
}

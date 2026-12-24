using PingVela;
using var db = new EncryptedHistory(args[0], "аккаунт", new byte[32]);
string result = db.Call("""{"op":"search","query":"проверка"}""");
if (!result.Contains("Проверка 🌿")) throw new System.Exception(result);
System.Console.WriteLine("Java → Rust/SQLCipher → .NET OK");

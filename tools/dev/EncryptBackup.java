import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.SecureRandom;
import javax.crypto.Cipher;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.PBEKeySpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * Test tool: wraps backup plaintext in Velvet's documented backup envelope
 * (docs/BACKUP_FORMAT.md), so test data can be restored on an emulator.
 *   java tools/dev/EncryptBackup.java <plain.json> <password> <out.velvet>
 */
public class EncryptBackup {
    public static void main(String[] a) throws Exception {
        byte[] plain = Files.readAllBytes(Path.of(a[0]));
        char[] password = a[1].toCharArray();
        int iterations = 600_000;
        SecureRandom rnd = new SecureRandom();
        byte[] salt = new byte[16];
        byte[] nonce = new byte[12];
        rnd.nextBytes(salt);
        rnd.nextBytes(nonce);
        ByteBuffer header = ByteBuffer.allocate(42);
        header.put("VELVETBK".getBytes(StandardCharsets.US_ASCII)).put((byte) 1).put((byte) 1)
            .putInt(iterations).put(salt).put(nonce);
        byte[] key = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
            .generateSecret(new PBEKeySpec(password, salt, iterations, 256)).getEncoded();
        Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
        c.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(key, "AES"), new GCMParameterSpec(128, nonce));
        c.updateAAD(header.array());
        byte[] ct = c.doFinal(plain);
        Files.write(Path.of(a[2]), ByteBuffer.allocate(42 + ct.length).put(header.array()).put(ct).array());
        System.out.println("Wrote " + a[2]);
    }
}

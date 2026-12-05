import java.io.FileInputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyFactory;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.security.PrivateKey;
import java.security.PublicKey;
import java.security.Signature;
import java.security.spec.X509EncodedKeySpec;
import java.util.Base64;
import java.util.HexFormat;
import java.util.Properties;

/**
 * Velvet release manifest tool. Run with the JDK directly: java tools/release/ReleaseTool.java <command>
 *
 *   public-key  <manifest-key.properties>                      prints the base64 X.509 public key
 *   manifest    <apk> <versionName> <versionCode> <minSdk> <certSha256> <notesFile> <out.json>
 *   sign        <manifest.json> <manifest-key.properties> <out.sig>
 *   verify      <manifest.json> <manifest.sig> <public-key.txt>
 *   sha256      <file>
 *
 * The properties file (outside the repository) holds storeFile, storePassword and keyAlias
 * for the PKCS12 keystore with the ECDSA P-256 manifest signing key.
 */
public class ReleaseTool {
    public static void main(String[] args) throws Exception {
        if (args.length == 0) usage();
        switch (args[0]) {
            case "public-key" -> {
                PrivateKeyAndPublic k = load(Path.of(args[1]));
                System.out.println(Base64.getEncoder().encodeToString(k.publicKey.getEncoded()));
            }
            case "manifest" -> manifest(args);
            case "sign" -> {
                byte[] manifest = Files.readAllBytes(Path.of(args[1]));
                PrivateKeyAndPublic k = load(Path.of(args[2]));
                Signature s = Signature.getInstance("SHA256withECDSA");
                s.initSign(k.privateKey);
                s.update(manifest);
                byte[] sig = s.sign();
                // Self-check against the public key before writing.
                Signature v = Signature.getInstance("SHA256withECDSA");
                v.initVerify(k.publicKey);
                v.update(manifest);
                if (!v.verify(sig)) throw new IllegalStateException("Signature self-check failed");
                Files.writeString(Path.of(args[3]), Base64.getEncoder().encodeToString(sig) + "\n");
            }
            case "verify" -> {
                byte[] manifest = Files.readAllBytes(Path.of(args[1]));
                byte[] sig = Base64.getDecoder().decode(Files.readString(Path.of(args[2])).trim());
                byte[] pub = Base64.getDecoder().decode(Files.readString(Path.of(args[3])).trim());
                PublicKey key = KeyFactory.getInstance("EC").generatePublic(new X509EncodedKeySpec(pub));
                Signature v = Signature.getInstance("SHA256withECDSA");
                v.initVerify(key);
                v.update(manifest);
                if (!v.verify(sig)) {
                    System.err.println("INVALID manifest signature");
                    System.exit(2);
                }
                System.out.println("Manifest signature valid");
            }
            case "sha256" -> System.out.println(sha256(Path.of(args[1])));
            default -> usage();
        }
    }

    private static void manifest(String[] a) throws Exception {
        if (a.length != 8) usage();
        Path apk = Path.of(a[1]);
        String versionName = a[2];
        long versionCode = Long.parseLong(a[3]);
        int minSdk = Integer.parseInt(a[4]);
        String cert = a[5].toLowerCase();
        String notes = Files.readString(Path.of(a[6]), StandardCharsets.UTF_8).strip();
        if (!versionName.matches("[0-9]+\\.[0-9]+\\.[0-9]+")) throw new IllegalArgumentException("versionName");
        if (!cert.matches("[0-9a-f]{64}")) throw new IllegalArgumentException("certSha256");
        if (notes.length() > 4000) throw new IllegalArgumentException("Release notes over 4000 characters");
        String json = "{\n"
            + "  \"format\": \"velvet-release-manifest\",\n"
            + "  \"formatVersion\": 1,\n"
            + "  \"packageName\": \"app.velvet\",\n"
            + "  \"versionName\": " + quote(versionName) + ",\n"
            + "  \"versionCode\": " + versionCode + ",\n"
            + "  \"minSdk\": " + minSdk + ",\n"
            + "  \"apk\": {\n"
            + "    \"name\": " + quote(apk.getFileName().toString()) + ",\n"
            + "    \"size\": " + Files.size(apk) + ",\n"
            + "    \"sha256\": " + quote(sha256(apk)) + "\n"
            + "  },\n"
            + "  \"signingCertSha256\": " + quote(cert) + ",\n"
            + "  \"releaseNotes\": " + quote(notes) + ",\n"
            + "  \"publishedAt\": " + quote(java.time.LocalDate.now().toString()) + "\n"
            + "}\n";
        Files.writeString(Path.of(a[7]), json, StandardCharsets.UTF_8);
    }

    private static String quote(String s) {
        StringBuilder b = new StringBuilder("\"");
        for (char c : s.toCharArray()) {
            switch (c) {
                case '"' -> b.append("\\\"");
                case '\\' -> b.append("\\\\");
                case '\n' -> b.append("\\n");
                case '\r' -> { }
                case '\t' -> b.append("\\t");
                default -> {
                    if (c < 0x20) b.append(String.format("\\u%04x", (int) c));
                    else b.append(c);
                }
            }
        }
        return b.append('"').toString();
    }

    static String sha256(Path p) throws Exception {
        MessageDigest d = MessageDigest.getInstance("SHA-256");
        try (InputStream in = Files.newInputStream(p)) {
            byte[] buf = new byte[1 << 16];
            int n;
            while ((n = in.read(buf)) > 0) d.update(buf, 0, n);
        }
        return HexFormat.of().formatHex(d.digest());
    }

    private record PrivateKeyAndPublic(PrivateKey privateKey, PublicKey publicKey) { }

    private static PrivateKeyAndPublic load(Path propsFile) throws Exception {
        Properties p = new Properties();
        try (InputStream in = new FileInputStream(propsFile.toFile())) {
            p.load(in);
        }
        char[] pw = p.getProperty("storePassword").toCharArray();
        KeyStore ks = KeyStore.getInstance("PKCS12");
        try (InputStream in = new FileInputStream(p.getProperty("storeFile"))) {
            ks.load(in, pw);
        }
        String alias = p.getProperty("keyAlias");
        PrivateKey key = (PrivateKey) ks.getKey(alias, pw);
        PublicKey pub = ks.getCertificate(alias).getPublicKey();
        if (!"EC".equals(key.getAlgorithm())) throw new IllegalStateException("Manifest key must be EC P-256");
        return new PrivateKeyAndPublic(key, pub);
    }

    private static void usage() {
        System.err.println("See the header of tools/release/ReleaseTool.java for usage.");
        System.exit(64);
    }
}

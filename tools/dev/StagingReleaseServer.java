import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpsConfigurator;
import com.sun.net.httpserver.HttpsServer;
import java.io.FileInputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.time.LocalTime;
import java.util.stream.Collectors;
import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;

/**
 * Emulator-only stand-in for GitHub Releases, used to test Velvet's updater end to end
 * with the "staging" build (which trusts this server's own test certificate).
 *
 *   java tools/dev/StagingReleaseServer.java <releaseDir> <keystore.p12> <password> [port]
 *
 * Serves, like GitHub:
 *   GET /repos/staging/velvet-android/releases/latest  release JSON listing every file in releaseDir
 *   GET /download/<name>                                302 redirect to /assets/<name>
 *   GET /assets/<name>                                  the file
 * Every request line and its headers are logged, to show exactly what the app sends.
 */
public class StagingReleaseServer {
    public static void main(String[] args) throws Exception {
        Path dir = Path.of(args[0]);
        int port = args.length > 3 ? Integer.parseInt(args[3]) : 8443;
        char[] pw = args[2].toCharArray();
        KeyStore ks = KeyStore.getInstance("PKCS12");
        try (FileInputStream in = new FileInputStream(args[1])) {
            ks.load(in, pw);
        }
        KeyManagerFactory kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        kmf.init(ks, pw);
        SSLContext ssl = SSLContext.getInstance("TLS");
        ssl.init(kmf.getKeyManagers(), null, null);

        HttpsServer server = HttpsServer.create(new InetSocketAddress(port), 0);
        server.setHttpsConfigurator(new HttpsConfigurator(ssl));
        String base = "https://10.0.2.2:" + port;
        server.createContext("/", ex -> {
            log(ex);
            String path = ex.getRequestURI().getPath();
            try {
                if (path.equals("/repos/staging/velvet-android/releases/latest")) {
                    String assets = Files.list(dir).filter(Files::isRegularFile).map(p -> {
                        try {
                            String n = p.getFileName().toString();
                            return "{\"name\":\"" + n + "\",\"browser_download_url\":\"" + base + "/download/" + n
                                + "\",\"size\":" + Files.size(p) + "}";
                        } catch (Exception e) {
                            throw new RuntimeException(e);
                        }
                    }).collect(Collectors.joining(","));
                    send(ex, 200, ("{\"tag_name\":\"staging\",\"draft\":false,\"prerelease\":false,\"assets\":[" + assets + "]}")
                        .getBytes(StandardCharsets.UTF_8));
                } else if (path.startsWith("/download/")) {
                    ex.getResponseHeaders().add("Location", base + "/assets/" + path.substring("/download/".length()));
                    ex.sendResponseHeaders(302, -1);
                    ex.close();
                } else if (path.startsWith("/assets/")) {
                    Path f = dir.resolve(path.substring("/assets/".length())).normalize();
                    if (!f.startsWith(dir) || !Files.isRegularFile(f)) {
                        send(ex, 404, new byte[0]);
                    } else {
                        send(ex, 200, Files.readAllBytes(f));
                    }
                } else {
                    send(ex, 404, new byte[0]);
                }
            } catch (Exception e) {
                e.printStackTrace();
                send(ex, 500, new byte[0]);
            }
        });
        server.start();
        System.out.println("Staging release server on " + base + " serving " + dir.toAbsolutePath());
    }

    private static void log(HttpExchange ex) {
        System.out.println(LocalTime.now() + " " + ex.getRequestMethod() + " " + ex.getRequestURI() + " headers="
            + ex.getRequestHeaders().entrySet().stream()
                .map(e -> e.getKey() + "=" + e.getValue())
                .sorted()
                .collect(Collectors.joining("; ")));
    }

    private static void send(HttpExchange ex, int code, byte[] body) {
        try (OutputStream out = ex.getResponseBody()) {
            ex.sendResponseHeaders(code, body.length == 0 ? -1 : body.length);
            if (body.length > 0) out.write(body);
        } catch (Exception e) {
            e.printStackTrace();
        }
    }
}

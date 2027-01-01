import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.security.PrivateKey;
import java.util.Properties;

// Run with Java 17+ using the same properties parsing as android/app/build.gradle.kts.
class CheckAndroidSigning {
    public static void main(String[] args) {
        if (args.length != 2) {
            System.err.println("Usage: java scripts/CheckAndroidSigning.java <keystore> <key.properties>");
            System.exit(1);
        }
        String error = "Cannot read key.properties. Check ANDROID_KEY_PROPERTIES_BASE64.";
        try {
            var keys = new Properties();
            try (var input = Files.newInputStream(Path.of(args[1]))) {
                keys.load(input);
            }
            for (String field : new String[]{"storeFile", "storePassword", "keyAlias", "keyPassword"}) {
                if (keys.getProperty(field, "").isBlank()) {
                    System.err.println("Missing or blank " + field + " in key.properties.");
                    System.exit(1);
                }
            }
            error = "Cannot open keystore with storePassword. Check that ANDROID_KEYSTORE_BASE64 "
                    + "and ANDROID_KEY_PROPERTIES_BASE64 are a matching pair in android-release.";
            var store = KeyStore.getInstance(Path.of(args[0]).toFile(),
                    keys.getProperty("storePassword").toCharArray());
            String alias = keys.getProperty("keyAlias");
            error = "keyAlias does not identify a private key in the release keystore.";
            if (!store.entryInstanceOf(alias, KeyStore.PrivateKeyEntry.class)) {
                throw new IllegalArgumentException();
            }
            error = "Cannot unlock the private key. Check keyPassword in key.properties.";
            if (!(store.getKey(alias, keys.getProperty("keyPassword").toCharArray()) instanceof PrivateKey)) {
                throw new IllegalArgumentException();
            }
        } catch (Exception e) {
            // Exceptions can contain decoded secret values.
            System.err.println(error);
            System.exit(1);
        }
        System.out.println("Android release signing credentials verified.");
    }
}

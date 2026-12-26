// Compile-time stubs mirroring Komga's SPI (org.gotson.komga.infrastructure.plugin.api).
// These classes are EXCLUDED from the plugin jar: at runtime the parent class loader
// supplies the real SPI, and plugin classes are compiled against these signatures.
package org.gotson.komga.infrastructure.plugin.api;

public interface KomgaPlugin {
    String getId();
    String getName();
    String getVersion();
    String getAuthor();
    String getDescription();
    String getConfigSchema();
    KomgaPluginType getType();
    void initialize(PluginContext context);
    void shutdown();
}

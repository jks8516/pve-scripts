package org.gotson.komga.infrastructure.plugin.api;

import java.util.Map;

public interface PluginContext {
    Map<String, String> getConfig();
    void info(String message);
    void warn(String message);
    void error(String message, Throwable throwable);
}

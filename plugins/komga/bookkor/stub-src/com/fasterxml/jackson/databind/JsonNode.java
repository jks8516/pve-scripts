// Compile-time stub for Jackson JsonNode. The real class is provided by Komga's
// parent class loader at runtime; excluded from the plugin jar.
package com.fasterxml.jackson.databind;

import java.util.Collections;
import java.util.Iterator;

public class JsonNode implements Iterable<JsonNode> {
    public JsonNode path(String name) { return null; }
    public String asText(String defaultValue) { return defaultValue; }
    public boolean isMissingNode() { return false; }
    public boolean isNull() { return false; }
    public Iterator<JsonNode> iterator() { return Collections.emptyIterator(); }
}

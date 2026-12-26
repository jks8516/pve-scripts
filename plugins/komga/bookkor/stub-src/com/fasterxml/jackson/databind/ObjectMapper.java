// Compile-time stubs for Jackson. The real classes are provided by Komga's parent
// class loader at runtime (com.fasterxml.jackson.* is on the plugin allow-list);
// the EXCLUDED from the plugin jar.
package com.fasterxml.jackson.databind;

import java.util.Collections;
import java.util.Iterator;

public class ObjectMapper {
    public JsonNode readTree(String content) throws Exception { return null; }
}

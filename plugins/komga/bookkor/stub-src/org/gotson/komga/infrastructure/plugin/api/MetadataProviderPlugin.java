package org.gotson.komga.infrastructure.plugin.api;

import java.util.List;

public interface MetadataProviderPlugin extends KomgaPlugin {
    List<PluginSearchResult> search(String query);
    PluginMetadataDetails getMetadata(String externalId);
}

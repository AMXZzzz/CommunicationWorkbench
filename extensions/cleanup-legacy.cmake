# Earlier builds staged the full Roslyn editor in the application directory.
file(GLOB legacy "${dest}/Microsoft.CodeAnalysis*.dll" "${dest}/*/Microsoft.CodeAnalysis*.resources.dll"
     "${dest}/Humanizer.dll" "${dest}/Microsoft.DiaSymReader.dll" "${dest}/System.Composition.*.dll")
if(legacy)
    file(REMOVE ${legacy})
endif()

# Incremental builds can still contain the duplicate v1.0.22 analyzer.
# The analyzer used by the editor ships inside Workbench.vsix.
foreach(name Microsoft.CodeAnalysis.dll Microsoft.CodeAnalysis.CSharp.dll ThirdPartyNotices.rtf
             Workbench.EventIndex.deps.json Workbench.EventIndex.dll
             Workbench.EventIndex.runtimeconfig.json Workbench.SDK.dll)
    file(REMOVE "${dest}/analyzer/${name}")
endforeach()

# Do not ship a stale shared sample or discard local edits in an old output folder.
set(sample "${dest}/../examples/BarcodeToPlc/Shared/Topics.cs")
if(EXISTS "${sample}")
    file(SHA256 "${sample}" digest)
    if(digest STREQUAL "51baa5b75d6da838b1785351219c414bf10b9093b2b64ce7efc371ca0e6f3383" OR
       digest STREQUAL "60f4c44ddc0477ca83d005c75ca536e8f5d5147ce29b6e1435b90d9d4bce7f49")
        file(REMOVE "${sample}")
    else()
        message(FATAL_ERROR "Modified sample in build output. Save it outside the output folder: ${sample}")
    endif()
endif()

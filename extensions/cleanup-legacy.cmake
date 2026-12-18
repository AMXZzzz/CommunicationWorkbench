# Earlier builds staged the full Roslyn editor in the application directory.
file(GLOB legacy "${dest}/Microsoft.CodeAnalysis*.dll" "${dest}/*/Microsoft.CodeAnalysis*.resources.dll"
     "${dest}/Humanizer.dll" "${dest}/Microsoft.DiaSymReader.dll" "${dest}/System.Composition.*.dll")
if(legacy)
    file(REMOVE ${legacy})
endif()

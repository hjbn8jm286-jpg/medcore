# Linux 302 knowledge and textbook illustrations

Apply `sh apply.sh /absolute/path/to/copied-linux301-source` to an isolated source copy.
The helper and ordinal data mirror Mac's chapter → edition-specific source ordinal → encounter order.
The view sorts public browsing before paging; search and private records retain their existing order.
The original signed knowledge records are unchanged.

Stage reviewed textbook resources with:

```
python3 stage-textbook-assets.py /absolute/MedCoreTextbookOriginals /absolute/source/MedCore.App/Assets/MedCoreTextbookOriginals
```

The staging script verifies every selected manifest, body and figure SHA-256 before copying;
it copies no annotations, user account data or unlisted files. The reviewed current set contains
343 anatomy figures and 28 TCM figures (375 files including two manifests and two texts).

The gallery prefers the user's existing per-edition directory. Only an absent edition falls
back to bundled Assets/MedCoreTextbookOriginals. Invalid or inaccessible user editions remain
visible errors. Directory selection continues to use the explicitly selected directory only.
The loader's existing no-follow file checks, PNG validation, edition and content pins remain.

Release packaging MUST include Assets/PublicKnowledgeSourceOrdinals.json and all 375 files in
Assets/MedCoreTextbookOriginals, in addition to the rebuilt DLLs. Linux 301's old assembler only
replaces DLLs, so cannot be reused unchanged. Keep the 301 release intact and build a new release.

OrderTests.cs exercises precedence, edition isolation, normalization, missing-ordinal stability,
and optional real 460-record identity preservation. Compile it together with LinuxKnowledgeOrder.cs
in a plain net10.0 console project. Pass Mac229PublicKnowledge.json and PublicKnowledgeSourceOrdinals.json
as arguments for the real-data test. Guest verification must additionally cover default resource
fallback, local resource preference, modified-manifest rejection, image preview and source-page opening.

The one-argument production catalog constructor also uses the bundled fallback so pictures
saved to Favorites and textbook/practice original-page actions keep working. Explicit folder
selection uses the three-argument constructor with no fallback unless it is the default root.

Guest non-UI smoke test: compile guest-tests/StartupHook.cs as a net10.0 library named
GuestTests.dll, then run the extracted release executable with:

```
DOTNET_STARTUP_HOOKS=/absolute/path/GuestTests.dll /absolute/extracted/MedCore/MedCore
```

The hook exits before GUI startup. It uses the production assembly and packaged native
libraries, validates all 371 PNGs and corresponding source pages, production sorting,
default/favorites fallback, valid-local preference, selected-directory isolation and tampered
local-manifest rejection. It creates and cleans only its own uniquely named temporary folder.

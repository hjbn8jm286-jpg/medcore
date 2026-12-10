from pathlib import Path
v=Path(__file__).resolve().parent;project=v.parents[1]
s=(v/'Harness.swift').read_text().replace('try await runHarness()','')
s+=(v/'TransportStubs.swift').read_text()+(project/'Sources/MedCoreCore/Sync/HTTPSyncTransport.swift').read_text()+'\ntry await transportHarness()\n'
(v/'TransportHarness.swift').write_text(s)

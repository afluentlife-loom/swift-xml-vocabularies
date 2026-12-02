import Foundation

/// Two jobs, one binary: a three-way differential and a throughput
/// comparison. Both need Saxon in the process, and nothing else here
/// does, so they share a package rather than each having one.
let mode = ProcessInfo.processInfo.environment["MODE"] ?? "differential"
switch mode {
case "benchmark":   try runBenchmark()
case "phases":      try runPhases()
case "scaling":     try runScaling()
case "hot":         try runHot()
case "small":       try runSmall()
case "scaffold":    try runScaffold()
case "seal":        try runSealCost()
case "leak":        try runLeakProbe()
case "contention":  try runContention()
case "real":        try runReal()
case "realphases":  try runRealPhases()
case "truncated":   try runTruncated()
case "expressions": try runExpressions()
case "functions":   try runFunctions()
case "patterns":    try runPatterns()
case "stability":   try runStability()
case "differential": try runDifferential()
default:
    print("MODE=differential | benchmark | phases | scaling | functions")
}

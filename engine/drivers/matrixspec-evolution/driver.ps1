[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Validate','Prepare','Run','Freeze','Audit','Judge','Summarize')][string]$Action,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [string]$PlanPath = '',
    [string]$InternalRunId,
    [string]$InternalCandidate,
    [int]$JudgeReplicate = 0,
    [switch]$Resume
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'harness.ps1')

if ($Action -ne 'Validate' -and [string]::IsNullOrWhiteSpace($PlanPath)) {
    throw "PlanPath is required for MatrixSpec evolution action '$Action'."
}

$parameters = @{
    ExperimentPath = $ExperimentPath
    PlanPath = $PlanPath
    InternalRunId = $InternalRunId
    InternalCandidate = $InternalCandidate
    JudgeReplicate = $JudgeReplicate
    Resume = $Resume.IsPresent
    DriverPath = $MyInvocation.MyCommand.Path
}

switch ($Action) {
    'Validate' { Invoke-MatrixEvolutionValidate @parameters }
    'Prepare' { Invoke-MatrixEvolutionPrepare @parameters }
    'Run' { Invoke-MatrixEvolutionRun @parameters }
    'Freeze' { Invoke-MatrixEvolutionFreeze @parameters }
    'Audit' { Invoke-MatrixEvolutionAudit @parameters }
    'Judge' { Invoke-MatrixEvolutionJudge @parameters }
    'Summarize' { Invoke-MatrixEvolutionSummarize @parameters }
}

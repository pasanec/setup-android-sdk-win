# ===============================
# Android SDK + Emulator Setup (Idempotent + Update Prompt)
# ===============================

# --- Config ---
$SdkRoot     = "D:\Android"   # change if needed
$ToolsUrl    = "https://dl.google.com/android/repository/commandlinetools-win-11076708_latest.zip"
$ZipPath     = "$env:TEMP\cmdline-tools.zip"
$ToolsDir    = "$SdkRoot\cmdline-tools\latest"
$AvdName     = "Pixel_5_API_34"
$SystemImage = "system-images;android-34;google_apis;x86_64"

# --- Function: Check Java ---
function Ensure-Java {
    Write-Host "🔍 Checking Java installation..."
    try {
        $javaVersionOutput = & java -version 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Java not found"
        }

        if ($javaVersionOutput -match '(\d+)\.(\d+)\.(\d+)') {
            $major = [int]$matches[1]
            Write-Host "✅ Java version $major found."
            if ($major -lt 17) {
                throw "Java version is older than 17."
            }
        }
        else {
            throw "Could not parse Java version."
        }
    }
    catch {
        Write-Host "☕ $_. Installing/Updating to Temurin JDK 17 via winget..."
        winget install --id EclipseAdoptium.Temurin.17.JDK -e --accept-package-agreements --accept-source-agreements
        if ($LASTEXITCODE -ne 0) {
            Write-Error "Winget installation failed."
            return
        }
    }

    # Ensure JAVA_HOME and Path
    Write-Host "🛠️ Configuring JAVA_HOME and Path..."
    $javaPath = (Get-Command java).Source
    $javaHome = Split-Path (Split-Path $javaPath -Parent) -Parent
    # Set JAVA_HOME for Machine
    [Environment]::SetEnvironmentVariable("JAVA_HOME", $javaHome, 2) # Machine
    Write-Host "   -> JAVA_HOME set to '$javaHome' for the machine."

    # Update Path for Machine
    $machinePath = [Environment]::GetEnvironmentVariable("Path", [EnvironmentVariableTarget]::Machine)
    $javaBinPath = Join-Path $javaHome "bin"
    if (-not ($machinePath -split ';' -contains $javaBinPath)) {
        $pathValue = $javaBinPath + ';' + $machinePath
        Write-Host "   -> Added '$javaBinPath' to the Path of the machine."
    } else {
        Write-Host "   -> Java bin directory is already in Path of the machine."
    }
}

# --- Function: Install or Update SDK Tools ---
function Install-AndroidSDK {
    if (-Not (Test-Path $ToolsDir)) {
        Write-Host "📦 Installing Android command-line tools..."
        New-Item -ItemType Directory -Force -Path $SdkRoot | Out-Null
        Invoke-WebRequest -Uri $ToolsUrl -OutFile $ZipPath
        Expand-Archive -Path $ZipPath -DestinationPath "$SdkRoot\cmdline-tools" -Force
        Rename-Item -Path "$SdkRoot\cmdline-tools\cmdline-tools" -NewName "latest" -Force
    }
    else {
        Write-Host "✅ Command-line tools already installed at $ToolsDir"
        $answer = Read-Host "Do you want to update cmdline-tools from Google? (y/N)"
        if ($answer -match '^[Yy]$') {
            Write-Host "⬇️ Updating cmdline-tools..."
            Invoke-WebRequest -Uri $ToolsUrl -OutFile $ZipPath
            Remove-Item -Recurse -Force $ToolsDir
            Expand-Archive -Path $ZipPath -DestinationPath "$SdkRoot\cmdline-tools" -Force
            Rename-Item -Path "$SdkRoot\cmdline-tools\cmdline-tools" -NewName "latest" -Force
            Write-Host "✅ cmdline-tools updated."
        }
        else {
            Write-Host "⏭️ Skipping cmdline-tools update."
        }
    }


    # Env vars
    [System.Environment]::SetEnvironmentVariable("ANDROID_SDK_ROOT", $SdkRoot, [System.EnvironmentVariableTarget]::Machine)
    $Paths = @("$ToolsDir\bin", "$SdkRoot\platform-tools", "$SdkRoot\emulator")
    foreach ($p in $Paths) {
        $oldPath = [System.Environment]::GetEnvironmentVariable("Path", [System.EnvironmentVariableTarget]::Machine)
        if ($oldPath -notlike "*$p*") {
            [System.Environment]::SetEnvironmentVariable("Path", "$oldPath;$p", [System.EnvironmentVariableTarget]::Machine)
        }
    }

    # Install SDK components if missing
    $sdkmanager = "$ToolsDir\bin\sdkmanager.bat"
    $packages = @("platform-tools", "platforms;android-34", "emulator", $SystemImage)
    foreach ($pkg in $packages) {
        $installed = & $sdkmanager --list | Select-String -Pattern $pkg -SimpleMatch -Quiet
        if (-not $installed) {
            Write-Host "⬇️ Installing $pkg ..."
            & $sdkmanager --sdk_root=$SdkRoot "$pkg"
        }
        else {
            Write-Host "✅ $pkg already installed."
        }
    }

    # Accept licenses silently
    $("y`n" * 20) | & $sdkmanager --sdk_root=$SdkRoot --licenses
}


# --- Function: Create AVD ---
function Ensure-AVD {
    $avdDir = "$env:USERPROFILE\.android\avd\$AvdName.avd"
    if (-Not (Test-Path $avdDir)) {
        Write-Host "📱 Creating AVD: $AvdName ..."
        & "$ToolsDir\bin\avdmanager.bat" create avd -n $AvdName -k "$SystemImage" --device "pixel_5" --force
    }
    else {
        Write-Host "✅ AVD $AvdName already exists."
    }
}

# --- Function: Setup Emulator Acceleration ---
function Setup-Acceleration {
    Write-Host "🔍 Detecting CPU vendor..."
    $cpu = Get-CimInstance Win32_Processor | Select-Object -ExpandProperty Manufacturer

    if ($cpu -match "Intel") {
        $haxmPath = "$SdkRoot\extras\intel\Hardware_Accelerated_Execution_Manager"
        if (-Not (Test-Path $haxmPath)) {
            Write-Host "💻 Intel CPU detected → Installing HAXM..."
            & "$ToolsDir\bin\sdkmanager.bat" --sdk_root=$SdkRoot "extras;intel;Hardware_Accelerated_Execution_Manager"
            $haxmInstaller = Get-ChildItem $haxmPath -Filter "*.exe" -Recurse | Select-Object -First 1
            if ($haxmInstaller) {
                Start-Process -FilePath $haxmInstaller.FullName -ArgumentList "/S" -Wait
                Write-Host "✅ Intel HAXM installed."
            }
            else {
                Write-Host "⚠️ HAXM installer not found."
            }
        }
        else {
            Write-Host "✅ Intel HAXM already installed."
        }
    }
    elseif ($cpu -match "AuthenticAMD") {
        Write-Host "🖥️ AMD CPU detected → Checking WHPX..."
        $whpx = Get-WindowsOptionalFeature -Online -FeatureName HypervisorPlatform
        if ($whpx.State -ne "Enabled") {
            Write-Host "⚡ Enabling WHPX..."
            Enable-WindowsOptionalFeature -Online -FeatureName HypervisorPlatform -All -NoRestart
            Write-Host "✅ WHPX enabled. Restart required."
        }
        else {
            Write-Host "✅ WHPX already enabled."
        }
    }
    else {
        Write-Host "⚠️ Unknown CPU vendor ($cpu). Please configure virtualization manually."
    }
}

# --- Main ---
Ensure-Java
Install-AndroidSDK
Ensure-AVD
Setup-Acceleration

Write-Host "`n✅ Setup complete!"
Write-Host "Restart your PC so PATH and virtualization changes take effect."
Write-Host "To start the emulator, run:"
Write-Host "    emulator -avd $AvdName"

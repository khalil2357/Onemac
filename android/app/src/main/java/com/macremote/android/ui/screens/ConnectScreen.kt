package com.macremote.android.ui.screens

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.macremote.android.model.DiscoveredMac
import com.macremote.android.model.PairedMacProfile
import com.macremote.android.network.ConnectionState
import com.macremote.android.ui.components.MacRemoteLogo
import com.macremote.android.ui.components.QrScannerDialog

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConnectScreen(
    connectionState: ConnectionState,
    savedProfiles: List<PairedMacProfile>,
    discoveredMacs: List<DiscoveredMac>,
    onScanQr: (String) -> Unit,
    onManualPair: (host: String, port: Int, fingerprint: String, code: String) -> Unit,
    onConnectProfile: (PairedMacProfile) -> Unit,
    onRemoveProfile: (PairedMacProfile) -> Unit
) {
    var showQrScanner by remember { mutableStateOf(false) }
    var showManualDialog by remember { mutableStateOf(false) }
    var prefillHost by remember { mutableStateOf("") }
    var prefillPort by remember { mutableStateOf("9842") }

    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        MacRemoteLogo(size = 32.dp)
                        Text("Mac Remote", fontWeight = FontWeight.SemiBold)
                    }
                },
                actions = {
                    if (connectionState == ConnectionState.CONNECTING) {
                        CircularProgressIndicator(
                            modifier = Modifier
                                .padding(end = 16.dp)
                                .size(20.dp),
                            strokeWidth = 2.dp
                        )
                    }
                }
            )
        }
    ) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
            contentPadding = PaddingValues(vertical = 16.dp)
        ) {
            item {
                Card(
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.primaryContainer)
                ) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(20.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        Text(
                            "Pair a Mac",
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Bold
                        )
                        Text(
                            "Open Mac Remote Control on your MacBook and scan the QR code to pair securely over TLS.",
                            style = MaterialTheme.typography.bodyMedium
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Button(onClick = { showQrScanner = true }) {
                                Icon(Icons.Rounded.QrCodeScanner, contentDescription = null)
                                Spacer(Modifier.width(8.dp))
                                Text("Scan QR Code")
                            }
                            OutlinedButton(onClick = {
                                prefillHost = ""
                                prefillPort = "9842"
                                showManualDialog = true
                            }) {
                                Text("Manual / Remote")
                            }
                        }
                    }
                }
            }

            if (savedProfiles.isNotEmpty()) {
                item {
                    Text(
                        "Paired Macs",
                        style = MaterialTheme.typography.titleSmall,
                        color = MaterialTheme.colorScheme.primary
                    )
                }
                items(savedProfiles, key = { it.fingerprintSha256 }) { profile ->
                    ElevatedCard(
                        onClick = { onConnectProfile(profile) }
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(16.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(Icons.Rounded.LaptopMac, contentDescription = null, modifier = Modifier.size(32.dp))
                            Spacer(Modifier.width(14.dp))
                            Column(modifier = Modifier.weight(1f)) {
                                Text(profile.macName, style = MaterialTheme.typography.titleMedium)
                                Text(
                                    "${profile.host}:${profile.port}",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                            IconButton(onClick = { onRemoveProfile(profile) }) {
                                Icon(Icons.Rounded.DeleteOutline, contentDescription = "Remove")
                            }
                        }
                    }
                }
            }

            item {
                Text(
                    "Discovered on Local Wi-Fi",
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.primary
                )
            }

            if (discoveredMacs.isEmpty()) {
                item {
                    Row(
                        modifier = Modifier.padding(vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(10.dp))
                        Text(
                            "Searching for Macs via Bonjour…",
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }
            } else {
                items(discoveredMacs, key = { "${it.serviceName}-${it.host}" }) { mac ->
                    OutlinedCard(
                        onClick = {
                            val existing = savedProfiles.firstOrNull { it.host == mac.host }
                            if (existing != null) {
                                onConnectProfile(existing)
                            } else {
                                prefillHost = mac.host
                                prefillPort = mac.port.toString()
                                showManualDialog = true
                            }
                        }
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(16.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(Icons.Rounded.Wifi, contentDescription = null)
                            Spacer(Modifier.width(14.dp))
                            Column(modifier = Modifier.weight(1f)) {
                                Text(mac.serviceName, style = MaterialTheme.typography.titleSmall)
                                Text(
                                    "${mac.host}:${mac.port}",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                            Text("Pair", color = MaterialTheme.colorScheme.primary)
                        }
                    }
                }
            }
        }
    }

    if (showQrScanner) {
        QrScannerDialog(
            onQrScanned = { raw ->
                showQrScanner = false
                onScanQr(raw)
            },
            onDismiss = { showQrScanner = false }
        )
    }

    if (showManualDialog) {
        ManualPairDialog(
            initialHost = prefillHost,
            initialPort = prefillPort,
            onDismiss = { showManualDialog = false },
            onPair = { host, port, fp, code ->
                showManualDialog = false
                onManualPair(host, port, fp, code)
            }
        )
    }
}

@Composable
private fun ManualPairDialog(
    initialHost: String,
    initialPort: String,
    onDismiss: () -> Unit,
    onPair: (host: String, port: Int, fingerprint: String, code: String) -> Unit
) {
    var host by remember { mutableStateOf(initialHost) }
    var port by remember { mutableStateOf(initialPort) }
    var fp by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Pair with Mac") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(value = host, onValueChange = { host = it }, label = { Text("Host / IP / Domain") }, singleLine = true)
                OutlinedTextField(value = port, onValueChange = { port = it }, label = { Text("Port") }, singleLine = true)
                OutlinedTextField(value = fp, onValueChange = { fp = it }, label = { Text("TLS Fingerprint (SHA-256)") }, singleLine = true)
                OutlinedTextField(value = code, onValueChange = { code = it }, label = { Text("6-Digit Pairing Code") }, singleLine = true)
            }
        },
        confirmButton = {
            Button(
                onClick = { onPair(host.trim(), port.toIntOrNull() ?: 9842, fp.trim(), code.trim()) },
                enabled = host.isNotBlank() && fp.isNotBlank() && code.isNotBlank()
            ) {
                Text("Pair")
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("Cancel") }
        }
    )
}

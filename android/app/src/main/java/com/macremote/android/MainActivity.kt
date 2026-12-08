package com.macremote.android

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.lifecycle.viewmodel.compose.viewModel
import com.macremote.android.network.ConnectionState
import com.macremote.android.ui.screens.ConnectScreen
import com.macremote.android.ui.screens.RemoteDashboardScreen
import com.macremote.android.ui.theme.MacRemoteTheme
import com.macremote.android.viewmodel.RemoteViewModel

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            MacRemoteTheme {
                val vm: RemoteViewModel = viewModel()
                val connectionState by vm.connectionState.collectAsState()
                val savedProfiles by vm.savedProfiles.collectAsState()
                val discoveredMacs by vm.discoveredMacs.collectAsState()
                val macName by vm.connectedMacName.collectAsState()
                val screenBitmap by vm.screenBitmap.collectAsState()
                val banner by vm.statusBanner.collectAsState()

                val snackbarHostState = remember { SnackbarHostState() }
                LaunchedEffect(banner) {
                    if (banner != null) {
                        snackbarHostState.showSnackbar(banner!!)
                        vm.clearBanner()
                    }
                }

                Scaffold(
                    snackbarHost = { SnackbarHost(snackbarHostState) }
                ) { innerPadding ->
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(innerPadding)
                    ) {
                        if (connectionState == ConnectionState.CONNECTED || connectionState == ConnectionState.RECONNECTING) {
                            RemoteDashboardScreen(
                                viewModel = vm,
                                connectionState = connectionState,
                                macName = macName,
                                screenBitmap = screenBitmap
                            )
                        } else {
                            ConnectScreen(
                                connectionState = connectionState,
                                savedProfiles = savedProfiles,
                                discoveredMacs = discoveredMacs,
                                onScanQr = { vm.pairWithQr(it) },
                                onManualPair = { host, port, fp, code -> vm.pairManual(host, port, fp, code) },
                                onConnectProfile = { vm.connectToProfile(it) },
                                onRemoveProfile = { vm.removeProfile(it) }
                            )
                        }
                    }
                }
            }
        }
    }
}

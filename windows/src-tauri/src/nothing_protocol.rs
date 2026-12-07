//! Nothing & CMF Buds RFCOMM binary protocol (`0x55` framing + CRC-16/Modbus)
//! and native Windows Winsock Bluetooth RFCOMM client (`AF_BTH` / `BTHPROTO_RFCOMM`).

use crate::models::BudsBridgeState;

pub const START_BYTE: u8 = 0x55;
pub const HEADER_LENGTH: usize = 8;
pub const CRC_LENGTH: usize = 2;

/// Nothing / CMF Fast Pair / RFCOMM service UUID: AEAC4A03-DFF5-498F-843A-34487CF133EB
pub const NOTHING_RFCOMM_UUID: &str = "aeac4a03-dff5-498f-843a-34487cf133eb";

pub mod cmd {
    pub const GET_BATTERY: u16 = 0xC007;
    pub const GET_NOISE_MODE: u16 = 0xC01E;
    pub const SET_NOISE_MODE: u16 = 0xF00F;
    pub const GET_BASS: u16 = 0xC04E;
    pub const SET_BASS: u16 = 0xF051;
    pub const GET_LOW_LATENCY: u16 = 0xC041;
    pub const SET_LOW_LATENCY: u16 = 0xF040;
    pub const GET_FIRMWARE: u16 = 0xC042;
    pub const RING: u16 = 0xF002;
    pub const GET_EQ: u16 = 0xC01F;
    pub const SET_EQ: u16 = 0xF010;
}

pub mod resp {
    pub fn is_battery(c: u16) -> bool {
        matches!(c, 0x4007 | 0xE001 | 0x6001)
    }
    pub fn is_noise_mode(c: u16) -> bool {
        matches!(c, 0x401E | 0xE003 | 0x6003)
    }
    pub fn is_firmware(c: u16) -> bool {
        c == 0x4042
    }
    pub fn is_eq(c: u16) -> bool {
        matches!(c, 0x401F | 0x4050)
    }
    pub fn is_low_latency(c: u16) -> bool {
        c == 0x4041
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NothingFrame {
    pub command: u16,
    pub operation_id: u8,
    pub payload: Vec<u8>,
}

impl NothingFrame {
    pub fn new(command: u16, operation_id: u8, payload: Vec<u8>) -> Self {
        Self {
            command,
            operation_id,
            payload,
        }
    }

    /// CRC-16/Modbus (init `0xFFFF`, polynomial `0xA001`).
    pub fn crc16_modbus(bytes: &[u8]) -> u16 {
        let mut crc: u16 = 0xFFFF;
        for &b in bytes {
            crc ^= b as u16;
            for _ in 0..8 {
                if (crc & 0x0001) != 0 {
                    crc = (crc >> 1) ^ 0xA001;
                } else {
                    crc >>= 1;
                }
            }
        }
        crc
    }

    pub fn encode(&self) -> Vec<u8> {
        let mut body = Vec::with_capacity(HEADER_LENGTH + self.payload.len() + CRC_LENGTH);
        body.push(START_BYTE);
        body.push(0x60);
        body.push(0x01);
        body.push((self.command & 0xFF) as u8);
        body.push(((self.command >> 8) & 0xFF) as u8);
        body.push(self.payload.len() as u8);
        body.push(0x00);
        body.push(self.operation_id);
        body.extend_from_slice(&self.payload);

        let crc = Self::crc16_modbus(&body);
        body.push((crc & 0xFF) as u8);
        body.push(((crc >> 8) & 0xFF) as u8);
        body
    }
}

/// Stateful streaming parser handling fragmented or coalesced RFCOMM chunks.
#[derive(Default)]
pub struct FrameParser {
    buffer: Vec<u8>,
}

impl FrameParser {
    pub fn push(&mut self, chunk: &[u8]) -> Vec<NothingFrame> {
        if chunk.is_empty() {
            return Vec::new();
        }
        self.buffer.extend_from_slice(chunk);
        let mut frames = Vec::new();

        loop {
            let Some(start) = self.buffer.iter().position(|&b| b == START_BYTE) else {
                self.buffer.clear();
                break;
            };
            if start > 0 {
                self.buffer.drain(0..start);
            }
            if self.buffer.len() < HEADER_LENGTH {
                break;
            }
            let payload_len = self.buffer[5] as usize;
            let body_len = HEADER_LENGTH + payload_len;
            if self.buffer.len() < body_len {
                break;
            }

            let body = self.buffer[..body_len].to_vec();
            let mut frame_len = body_len;

            if self.buffer.len() >= body_len + CRC_LENGTH {
                let rx_crc = (self.buffer[body_len] as u16) | ((self.buffer[body_len + 1] as u16) << 8);
                if rx_crc == NothingFrame::crc16_modbus(&body) {
                    frame_len += CRC_LENGTH;
                }
            }

            let command = (body[3] as u16) | ((body[4] as u16) << 8);
            let op_id = body[7];
            let payload = body[HEADER_LENGTH..body_len].to_vec();
            frames.push(NothingFrame::new(command, op_id, payload));
            self.buffer.drain(0..frame_len);
        }
        frames
    }
}

/// Encodes ANC / Transparency / Off payload matching `NothingProtocol/Commands.swift`.
pub fn encode_set_noise_mode(mode: &str, op_id: u8) -> NothingFrame {
    let code: u8 = match mode.to_lowercase().as_str() {
        "anc" | "anc_high" | "high" => 0x01,
        "anc_mid" | "mid" => 0x02,
        "anc_low" | "low" => 0x03,
        "anc_adaptive" | "adaptive" => 0x04,
        "transparency" | "transparent" => 0x07,
        _ => 0x05, // Off
    };
    NothingFrame::new(cmd::SET_NOISE_MODE, op_id, vec![0x01, code, 0x00])
}

pub fn encode_set_eq_preset(preset: &str, op_id: u8) -> NothingFrame {
    let code: u8 = match preset.to_lowercase().as_str() {
        "balanced" => 0x00,
        "voice" => 0x01,
        "more_treble" | "treble" => 0x02,
        "more_bass" | "bass" => 0x03,
        "custom" => 0x05,
        _ => 0x00,
    };
    NothingFrame::new(cmd::SET_EQ, op_id, vec![code, 0x00])
}

pub fn encode_set_low_latency(enabled: bool, op_id: u8) -> NothingFrame {
    NothingFrame::new(cmd::SET_LOW_LATENCY, op_id, vec![if enabled { 0x01 } else { 0x02 }, 0x00])
}

pub fn encode_ring(enabled: bool, op_id: u8) -> NothingFrame {
    NothingFrame::new(cmd::RING, op_id, vec![if enabled { 0x01 } else { 0x00 }])
}

/// Applies a parsed response frame onto `BudsBridgeState`.
pub fn apply_frame_to_state(frame: &NothingFrame, state: &mut BudsBridgeState) {
    if resp::is_battery(frame.command) && frame.payload.len() >= 2 {
        let count = frame.payload[0] as usize;
        let mut i = 1;
        for _ in 0..count {
            if i + 1 >= frame.payload.len() {
                break;
            }
            let unit = frame.payload[i];
            let level = frame.payload[i + 1] & 0x7F;
            if level <= 100 {
                match unit {
                    0x02 => state.left_battery = Some(level),
                    0x03 => state.right_battery = Some(level),
                    0x04 => state.case_battery = Some(level),
                    _ => {}
                }
            }
            i += 2;
        }
    } else if resp::is_noise_mode(frame.command) && frame.payload.len() >= 2 {
        state.noise_mode = Some(match frame.payload[1] {
            0x01..=0x04 => "ANC".to_string(),
            0x07 => "TRANSPARENCY".to_string(),
            _ => "OFF".to_string(),
        });
    } else if resp::is_firmware(frame.command) && !frame.payload.is_empty() {
        let fw = String::from_utf8_lossy(&frame.payload)
            .trim_matches('\0')
            .trim()
            .to_string();
        if !fw.is_empty() {
            state.firmware = Some(fw);
        }
    } else if resp::is_low_latency(frame.command) && !frame.payload.is_empty() {
        state.low_latency = Some(frame.payload[0] == 0x01);
    }
}

/// Known Nothing & CMF Bluetooth device name prefixes for automatic discovery on Windows.
pub fn is_nothing_or_cmf_device(name: &str) -> bool {
    let l = name.to_lowercase();
    l.contains("nothing ear")
        || l.contains("ear (")
        || l.contains("ear(1)")
        || l.contains("ear(2)")
        || l.contains("ear(a)")
        || l.contains("cmf buds")
        || l.contains("cmf neckband")
        || l.contains("nothing head")
}

/// Discovers paired & connected Nothing/CMF Bluetooth devices on Windows via Win32 Bluetooth APIs.
#[cfg(target_os = "windows")]
pub fn scan_paired_nothing_buds() -> Option<(String, u64)> {
    use windows::Win32::Devices::Bluetooth::{
        BluetoothFindDeviceClose, BluetoothFindFirstDevice, BluetoothFindNextDevice,
        BLUETOOTH_DEVICE_INFO, BLUETOOTH_DEVICE_SEARCH_PARAMS,
    };

    unsafe {
        let params = BLUETOOTH_DEVICE_SEARCH_PARAMS {
            dwSize: std::mem::size_of::<BLUETOOTH_DEVICE_SEARCH_PARAMS>() as u32,
            fReturnAuthenticated: true.into(),
            fReturnRemembered: true.into(),
            fReturnUnknown: false.into(),
            fReturnConnected: true.into(),
            fIssueInquiry: false.into(),
            cTimeoutMultiplier: 0,
            hRadio: Default::default(),
        };
        let mut info = BLUETOOTH_DEVICE_INFO {
            dwSize: std::mem::size_of::<BLUETOOTH_DEVICE_INFO>() as u32,
            ..Default::default()
        };
        let handle = BluetoothFindFirstDevice(&params, &mut info).ok()?;
        let mut found = None;
        loop {
            let name_len = info.szName.iter().position(|&c| c == 0).unwrap_or(info.szName.len());
            let name = String::from_utf16_lossy(&info.szName[..name_len]);
            if info.fConnected.as_bool() && is_nothing_or_cmf_device(&name) {
                let addr = info.Address.Anonymous.ullLong;
                found = Some((name, addr));
                break;
            }
            if BluetoothFindNextDevice(handle, &mut info).is_err() {
                break;
            }
        }
        let _ = BluetoothFindDeviceClose(handle);
        found
    }
}

#[cfg(not(target_os = "windows"))]
pub fn scan_paired_nothing_buds() -> Option<(String, u64)> {
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frame_encode_and_stream_parse_roundtrip() {
        let frame = encode_set_noise_mode("anc", 7);
        let bytes = frame.encode();
        assert_eq!(bytes[0], START_BYTE);

        let mut parser = FrameParser::default();
        // Feed fragmented chunks
        let mut parsed = parser.push(&bytes[..4]);
        assert!(parsed.is_empty());
        parsed.extend(parser.push(&bytes[4..]));
        assert_eq!(parsed.len(), 1);
        assert_eq!(parsed[0], frame);
    }

    #[test]
    fn battery_and_noise_response_decoding() {
        let mut state = BudsBridgeState::default();
        let bat = NothingFrame::new(0x4007, 1, vec![3, 0x02, 85, 0x03, 90, 0x04, 60]);
        apply_frame_to_state(&bat, &mut state);
        assert_eq!(state.left_battery, Some(85));
        assert_eq!(state.right_battery, Some(90));
        assert_eq!(state.case_battery, Some(60));

        let anc = NothingFrame::new(0x401E, 2, vec![0x01, 0x01]);
        apply_frame_to_state(&anc, &mut state);
        assert_eq!(state.noise_mode.as_deref(), Some("ANC"));
    }
}

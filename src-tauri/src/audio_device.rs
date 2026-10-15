use serde::{Deserialize, Serialize};

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct AudioOutputDeviceInfo {
    pub id: u32,
    pub uid: String,
    pub name: String,
    pub is_default: bool,
}

#[cfg(target_os = "macos")]
mod macos_impl {
    use super::AudioOutputDeviceInfo;
    use std::ffi::c_void;

    #[repr(C)]
    struct AudioObjectPropertyAddress {
        m_selector: u32,
        m_scope: u32,
        m_element: u32,
    }

    #[link(name = "CoreAudio", kind = "framework")]
    #[link(name = "CoreFoundation", kind = "framework")]
    unsafe extern "C" {
        fn AudioObjectGetPropertyDataSize(
            in_object_id: u32,
            in_address: *const AudioObjectPropertyAddress,
            in_qualifier_data_size: u32,
            in_qualifier_data: *const c_void,
            out_data_size: *mut u32,
        ) -> i32;

        fn AudioObjectGetPropertyData(
            in_object_id: u32,
            in_address: *const AudioObjectPropertyAddress,
            in_qualifier_data_size: u32,
            in_qualifier_data: *const c_void,
            io_data_size: *mut u32,
            out_data: *mut c_void,
        ) -> i32;

        fn AudioObjectSetPropertyData(
            in_object_id: u32,
            in_address: *const AudioObjectPropertyAddress,
            in_qualifier_data_size: u32,
            in_qualifier_data: *const c_void,
            in_data_size: u32,
            in_data: *const c_void,
        ) -> i32;

        fn CFStringGetCString(
            the_string: *const c_void,
            buffer: *mut u8,
            buffer_size: isize,
            encoding: u32,
        ) -> bool;

        fn CFRelease(cf: *const c_void);
    }

    const K_AUDIO_OBJECT_SYSTEM_OBJECT: u32 = 1;
    const K_AUDIO_OBJECT_PROPERTY_SCOPE_GLOBAL: u32 = 0x676c6f62; // 'glob'
    const K_AUDIO_OBJECT_PROPERTY_ELEMENT_MAIN: u32 = 0;
    const K_AUDIO_HARDWARE_PROPERTY_DEVICES: u32 = 0x64657623; // 'dev#'
    const K_AUDIO_HARDWARE_PROPERTY_DEFAULT_OUTPUT_DEVICE: u32 = 0x644f7574; // 'dOut'
    const K_AUDIO_HARDWARE_PROPERTY_DEFAULT_SYSTEM_OUTPUT_DEVICE: u32 = 0x734f7574; // 'sOut'
    const K_AUDIO_DEVICE_PROPERTY_STREAMS: u32 = 0x73746d23; // 'stm#'
    const K_AUDIO_DEVICE_PROPERTY_SCOPE_OUTPUT: u32 = 0x6f757470; // 'outp'
    const K_AUDIO_OBJECT_PROPERTY_NAME: u32 = 0x6c6e616d; // 'lnam'
    const K_AUDIO_DEVICE_PROPERTY_DEVICE_UID: u32 = 0x75696420; // 'uid '
    const K_CF_STRING_ENCODING_UTF8: u32 = 0x08000100;

    fn get_cf_string(obj_id: u32, selector: u32) -> String {
        let addr = AudioObjectPropertyAddress {
            m_selector: selector,
            m_scope: K_AUDIO_OBJECT_PROPERTY_SCOPE_GLOBAL,
            m_element: K_AUDIO_OBJECT_PROPERTY_ELEMENT_MAIN,
        };
        let mut cf_str: *const c_void = std::ptr::null();
        let mut size = std::mem::size_of::<*const c_void>() as u32;
        unsafe {
            let res = AudioObjectGetPropertyData(
                obj_id,
                &addr,
                0,
                std::ptr::null(),
                &mut size,
                &mut cf_str as *mut _ as *mut c_void,
            );
            if res != 0 || cf_str.is_null() {
                return String::new();
            }
            let mut buf = [0u8; 256];
            let ok = CFStringGetCString(cf_str, buf.as_mut_ptr(), buf.len() as isize, K_CF_STRING_ENCODING_UTF8);
            CFRelease(cf_str);
            if ok {
                let len = buf.iter().position(|&c| c == 0).unwrap_or(buf.len());
                String::from_utf8_lossy(&buf[..len]).trim().to_string()
            } else {
                String::new()
            }
        }
    }

    pub fn get_devices() -> Result<Vec<AudioOutputDeviceInfo>, String> {
        let addr_devices = AudioObjectPropertyAddress {
            m_selector: K_AUDIO_HARDWARE_PROPERTY_DEVICES,
            m_scope: K_AUDIO_OBJECT_PROPERTY_SCOPE_GLOBAL,
            m_element: K_AUDIO_OBJECT_PROPERTY_ELEMENT_MAIN,
        };
        let mut data_size = 0u32;
        unsafe {
            let res = AudioObjectGetPropertyDataSize(
                K_AUDIO_OBJECT_SYSTEM_OBJECT,
                &addr_devices,
                0,
                std::ptr::null(),
                &mut data_size,
            );
            if res != 0 {
                return Err(format!("AudioObjectGetPropertyDataSize failed: {}", res));
            }
            let count = (data_size as usize) / std::mem::size_of::<u32>();
            let mut devices = vec![0u32; count];
            let res = AudioObjectGetPropertyData(
                K_AUDIO_OBJECT_SYSTEM_OBJECT,
                &addr_devices,
                0,
                std::ptr::null(),
                &mut data_size,
                devices.as_mut_ptr() as *mut c_void,
            );
            if res != 0 {
                return Err(format!("AudioObjectGetPropertyData failed: {}", res));
            }

            let mut default_id = 0u32;
            let mut def_size = std::mem::size_of::<u32>() as u32;
            let addr_def = AudioObjectPropertyAddress {
                m_selector: K_AUDIO_HARDWARE_PROPERTY_DEFAULT_OUTPUT_DEVICE,
                m_scope: K_AUDIO_OBJECT_PROPERTY_SCOPE_GLOBAL,
                m_element: K_AUDIO_OBJECT_PROPERTY_ELEMENT_MAIN,
            };
            let _ = AudioObjectGetPropertyData(
                K_AUDIO_OBJECT_SYSTEM_OBJECT,
                &addr_def,
                0,
                std::ptr::null(),
                &mut def_size,
                &mut default_id as *mut _ as *mut c_void,
            );

            let mut output_devices = Vec::new();
            for dev in devices {
                let addr_streams = AudioObjectPropertyAddress {
                    m_selector: K_AUDIO_DEVICE_PROPERTY_STREAMS,
                    m_scope: K_AUDIO_DEVICE_PROPERTY_SCOPE_OUTPUT,
                    m_element: 0,
                };
                let mut streams_size = 0u32;
                let res = AudioObjectGetPropertyDataSize(
                    dev,
                    &addr_streams,
                    0,
                    std::ptr::null(),
                    &mut streams_size,
                );
                if res != 0 || streams_size == 0 {
                    continue; // Input-only or no output streams
                }

                let name = get_cf_string(dev, K_AUDIO_OBJECT_PROPERTY_NAME);
                let uid = get_cf_string(dev, K_AUDIO_DEVICE_PROPERTY_DEVICE_UID);
                if name.is_empty() {
                    continue;
                }

                output_devices.push(AudioOutputDeviceInfo {
                    id: dev,
                    uid,
                    name,
                    is_default: dev == default_id,
                });
            }

            Ok(output_devices)
        }
    }

    pub fn set_default_device(device_id: u32) -> Result<bool, String> {
        let addr_def = AudioObjectPropertyAddress {
            m_selector: K_AUDIO_HARDWARE_PROPERTY_DEFAULT_OUTPUT_DEVICE,
            m_scope: K_AUDIO_OBJECT_PROPERTY_SCOPE_GLOBAL,
            m_element: K_AUDIO_OBJECT_PROPERTY_ELEMENT_MAIN,
        };
        unsafe {
            let res = AudioObjectSetPropertyData(
                K_AUDIO_OBJECT_SYSTEM_OBJECT,
                &addr_def,
                0,
                std::ptr::null(),
                std::mem::size_of::<u32>() as u32,
                &device_id as *const _ as *const c_void,
            );
            if res != 0 {
                return Err(format!("Failed to set output device: OSStatus {}", res));
            }

            // Also update system alerts output device
            let addr_sys = AudioObjectPropertyAddress {
                m_selector: K_AUDIO_HARDWARE_PROPERTY_DEFAULT_SYSTEM_OUTPUT_DEVICE,
                m_scope: K_AUDIO_OBJECT_PROPERTY_SCOPE_GLOBAL,
                m_element: K_AUDIO_OBJECT_PROPERTY_ELEMENT_MAIN,
            };
            let _ = AudioObjectSetPropertyData(
                K_AUDIO_OBJECT_SYSTEM_OBJECT,
                &addr_sys,
                0,
                std::ptr::null(),
                std::mem::size_of::<u32>() as u32,
                &device_id as *const _ as *const c_void,
            );

            Ok(true)
        }
    }
}

#[cfg(not(target_os = "macos"))]
mod fallback_impl {
    use super::AudioOutputDeviceInfo;

    pub fn get_devices() -> Result<Vec<AudioOutputDeviceInfo>, String> {
        Ok(vec![AudioOutputDeviceInfo {
            id: 0,
            uid: "default".to_string(),
            name: "Default System Output".to_string(),
            is_default: true,
        }])
    }

    pub fn set_default_device(_device_id: u32) -> Result<bool, String> {
        Ok(true)
    }
}

#[tauri::command]
pub fn get_audio_output_devices() -> Result<Vec<AudioOutputDeviceInfo>, String> {
    #[cfg(target_os = "macos")]
    {
        macos_impl::get_devices()
    }
    #[cfg(not(target_os = "macos"))]
    {
        fallback_impl::get_devices()
    }
}

#[tauri::command]
pub fn set_audio_output_device(device_id: u32) -> Result<bool, String> {
    #[cfg(target_os = "macos")]
    {
        macos_impl::set_default_device(device_id)
    }
    #[cfg(not(target_os = "macos"))]
    {
        fallback_impl::set_default_device(device_id)
    }
}

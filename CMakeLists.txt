cmake_minimum_required(VERSION 3.16)

set(CMAKE_TOOLCHAIN_FILE ${CMAKE_SOURCE_DIR}/cmake/z88dk_toolchain.cmake)

project(Zeal8bitOS ASM)

# Load extra files
include(cmake/zos_config.cmake)
include(cmake/zos_utils.cmake)

# Global variables
set(OS_TARGET os)
if(NOT DEFINED config)
    set(CONFIG_FILE "${CMAKE_SOURCE_DIR}/os.conf")
else()
    set(CONFIG_FILE "${CMAKE_SOURCE_DIR}/${config}")
    unset(config CACHE)  # Clear it so it's not reused
endif()
message(STATUS "Using config file: ${CONFIG_FILE}")
# Different kernel profiles may be built from the same checkout.
set(CONFIG_ASM "${CMAKE_CURRENT_BINARY_DIR}/osconfig.asm")
set(VERSION_FILE "${CMAKE_BINARY_DIR}/version.txt")

find_program(PYTHON NAMES python3 REQUIRED)

zos_get_python_path(PYTHON_PATH)
zos_get_tools_path(TOOLS_PATH)
zos_load_config(${CONFIG_FILE})
zos_generate_version(${VERSION_FILE})

# Create the final executable, sources will be populated later
add_executable("${OS_TARGET}")

# Browse the kernel
add_subdirectory(kernel)
# Target sources
add_subdirectory("target/${CONFIG_TARGET}")
# Romdisk project
add_subdirectory(romdisk)


# Retrieve all the properties and make them variables, let's keep the local variables in lower case.
get_property(linkerscript GLOBAL PROPERTY LINKERSCRIPT)
get_property(kernel_srcs GLOBAL PROPERTY KERNEL_SRCS)
get_property(kernel_includes GLOBAL PROPERTY KERNEL_INCLUDES)
get_property(kernel_link_flags GLOBAL PROPERTY KERNEL_LINKFLAGS)
get_property(target_srcs GLOBAL PROPERTY TARGET_SRCS)
get_property(target_flags GLOBAL PROPERTY TARGET_FLAGS)
get_property(target_link_flags GLOBAL PROPERTY TARGET_LINKFLAGS)
get_property(target_includes GLOBAL PROPERTY TARGET_INCLUDES)

# Make sure a linker script was provided
if(linkerscript STREQUAL "")
    message(FATAL_ERROR "A linker script must be defined and given to target_add_srcs")
endif()
target_sources(${OS_TARGET} PUBLIC ${linkerscript} ${kernel_srcs} ${target_srcs})
set_source_files_properties(${linkerscript} ${kernel_srcs} ${target_srcs}
                            OBJECT_DEPENDS ${CONFIG_ASM})

set_property(SOURCE kernel/fs/zealfs_v1.asm kernel/fs/zealfs_v2.asm APPEND PROPERTY
             OBJECT_DEPENDS "${CMAKE_SOURCE_DIR}/kernel/fs/zealfs_mount.asm")

# Compile the shared reader in the filesystem section. Each wrapper is a
# separate translation unit so private labels remain local to their module.
if(CONFIG_KERNEL_ENABLE_FAT16_SUPPORT)
    set(FAT16_ASM "${CMAKE_SOURCE_DIR}/../asm" CACHE PATH "zeal-fat16 assembly directory")
    include("${FAT16_ASM}/reader.cmake")
    target_include_directories(os PRIVATE "${FAT16_ASM}/include")
    set_property(SOURCE kernel/fs/fat16.asm APPEND PROPERTY OBJECT_DEPENDS
                 "${FAT16_ASM}/include/fat16_h.asm")
    foreach(module IN LISTS FAT16_MODULES)
        set(source "${FAT16_ASM}/lib/${module}.asm")
        set(wrapper "${CMAKE_CURRENT_BINARY_DIR}/fat16/${module}.asm")
        file(GENERATE OUTPUT "${wrapper}" CONTENT "    SECTION KERNEL_FS_TEXT\n    INCLUDE \"${source}\"\n")
        target_sources(os PRIVATE "${wrapper}")
        set_source_files_properties("${wrapper}" PROPERTIES
            OBJECT_DEPENDS "${source};${FAT16_ASM}/include/fat16_h.asm")
    endforeach()
endif()

# Set the include directories
target_include_directories(${OS_TARGET} PUBLIC
                           "${CMAKE_CURRENT_BINARY_DIR}"
                           "${CMAKE_SOURCE_DIR}/include/"
                           ${kernel_includes}
                           ${target_includes})

target_compile_options(${OS_TARGET} PUBLIC ${target_flags})
target_link_options(${OS_TARGET} PUBLIC ${kernel_link_flags} ${target_link_flags})

# Optional menuconfig integration
add_custom_target(menuconfig
    COMMAND env MENUCONFIG_STYLE=aquatic KCONFIG_CONFIG="os.conf" ${PYTHON_PATH}/menuconfig
    WORKING_DIRECTORY ${CMAKE_SOURCE_DIR}
    COMMENT "Launch menuconfig"
)
# Switching to an older profile must also regenerate the assembler config.
configure_file("${CONFIG_FILE}" "${CMAKE_CURRENT_BINARY_DIR}/kernel.conf" COPYONLY)

# Add a target for alldefconfig so that it can be invoked with `cmake --build build --target alldefconfig`
add_custom_target(alldefconfig
    COMMAND env KCONFIG_CONFIG="os.conf" ${PYTHON_PATH}/alldefconfig
    WORKING_DIRECTORY ${CMAKE_SOURCE_DIR}
    COMMENT "Generating default configuration"
)
# Also make `alldefconfig` a command so that the asm config is linked to it. If the build is launched without
# having the config asm file, this command will be used
add_custom_command(
    OUTPUT ${CONFIG_ASM}
    COMMAND ${PYTHON} ${CMAKE_SOURCE_DIR}/tools/config_to_asm.py ${CONFIG_FILE} ${CONFIG_ASM}
    WORKING_DIRECTORY ${CMAKE_SOURCE_DIR}
    DEPENDS ${CONFIG_FILE} ${CMAKE_CURRENT_BINARY_DIR}/kernel.conf ${CMAKE_SOURCE_DIR}/tools/config_to_asm.py
    COMMENT "Generate osconfig.asm"
)

# z80asm emits a separate binary for each origin. Keep os.bin bootable
# on its own and place the optional RAM image ahead of the ROM disk.
if(CONFIG_KERNEL_RAM_IMAGE)
    if(NOT CONFIG_TARGET_ZEAL_8_BIT OR NOT CONFIG_KERNEL_TARGET_HAS_MMU)
        message(FATAL_ERROR "The kernel RAM image requires the Zeal 8-bit MMU")
    endif()
    if(CONFIG_ENABLE_ROMDISK AND CONFIG_ROMDISK_OFFSET_PAGES LESS 2)
        message(FATAL_ERROR "The kernel RAM image requires ROM disk offset >= 2")
    endif()
    set(pack_kernel "${TOOLS_PATH}/pack_kernel.py")
    set_property(TARGET ${OS_TARGET} APPEND PROPERTY LINK_DEPENDS "${pack_kernel}")
    add_custom_command(TARGET ${OS_TARGET} POST_BUILD
        COMMAND ${PYTHON} "${pack_kernel}" ${OS_TARGET} ${CONFIG_KERNEL_STACK_ADDR}
        COMMENT "Pack the resident kernel and RAM image"
        VERBATIM)
else()
    add_custom_command(TARGET ${OS_TARGET} POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy ${OS_TARGET}_RST_VECTORS.bin ${OS_TARGET}.bin
        COMMENT "Renaming ${OS_TARGET}_RST_VECTORS.bin → ${OS_TARGET}.bin")
endif()

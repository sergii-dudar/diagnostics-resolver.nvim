#!/usr/bin/env bash
# Render the demo GIF with VHS (https://github.com/charmbracelet/vhs).
#
#   demo/render.sh               renders each tape of this folder
#   demo/render.sh demo.tape     renders one tape
#
# A tape runs the Neovim of this machine with its real config, jdtls and mapstruct.nvim. The demo
# project is a throwaway Maven project with MapStruct, built again for each tape. MapStruct and its
# processor must be in the local Maven repository (`mvn compile` in the project gets them).
# Set DEMO_PROJECT to change the project path (the folder name must be `acme-shop`).
set -euo pipefail

demo_dir="$(cd "$(dirname "$0")" && pwd)"
export DEMO_PROJECT="${DEMO_PROJECT:-/tmp/acme-shop}"

if ! command -v vhs >/dev/null; then
    echo "vhs is not on PATH" >&2
    exit 1
fi
if [[ "$(basename "$DEMO_PROJECT")" != "acme-shop" ]]; then
    echo "DEMO_PROJECT must end with /acme-shop: the script deletes this folder" >&2
    exit 1
fi

state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/nvim"
data_dir="${XDG_DATA_HOME:-$HOME/.local/share}/nvim"
cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/nvim"
package_dir="$DEMO_PROJECT/src/main/java/com/acme/order"

# Write one Java file of the demo package: the name of the type, then its source after the package line.
java_file() {
    printf 'package com.acme.order;\n\n%s\n' "$2" >"$package_dir/$1.java"
}

# The project: a pom with MapStruct and its processor, small records and enums, and a mapper with
# three problems that MapStruct reports.
build_project() {
    rm -rf "$DEMO_PROJECT"
    mkdir -p "$package_dir"

    cat >"$DEMO_PROJECT/pom.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<project xmlns="http://maven.apache.org/POM/4.0.0"
         xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
         xsi:schemaLocation="http://maven.apache.org/POM/4.0.0 http://maven.apache.org/xsd/maven-4.0.0.xsd">
    <modelVersion>4.0.0</modelVersion>

    <groupId>com.acme</groupId>
    <artifactId>acme-shop</artifactId>
    <version>1.0.0</version>

    <properties>
        <maven.compiler.release>21</maven.compiler.release>
        <project.build.sourceEncoding>UTF-8</project.build.sourceEncoding>
        <mapstruct.version>1.6.3</mapstruct.version>
    </properties>

    <dependencies>
        <dependency>
            <groupId>org.mapstruct</groupId>
            <artifactId>mapstruct</artifactId>
            <version>${mapstruct.version}</version>
        </dependency>
    </dependencies>

    <build>
        <plugins>
            <plugin>
                <groupId>org.apache.maven.plugins</groupId>
                <artifactId>maven-compiler-plugin</artifactId>
                <version>3.15.0</version>
                <configuration>
                    <annotationProcessorPaths>
                        <path>
                            <groupId>org.mapstruct</groupId>
                            <artifactId>mapstruct-processor</artifactId>
                            <version>${mapstruct.version}</version>
                        </path>
                    </annotationProcessorPaths>
                </configuration>
            </plugin>
        </plugins>
    </build>
</project>
XML

    java_file Order 'public record Order(String id, String customer) {
}'
    java_file OrderDto 'import java.time.Instant;

public record OrderDto(String id, String customer, String note, Instant createdAt) {
}'
    java_file PaymentStatus 'public enum PaymentStatus {
    NEW, PAID, PENDING, SETTLED
}'
    java_file PaymentStatusDto 'public enum PaymentStatusDto {
    NEW, PAID
}'
    java_file Payment 'public record Payment(String id, PaymentStatus status) {
}'
    java_file PaymentDto 'public record PaymentDto(String id, PaymentStatusDto status) {
}'
    java_file Address 'public record Address(String city, String street) {
}'
    java_file Shipment 'public record Shipment(String id, Address address) {
}'
    java_file ShipmentDto 'public record ShipmentDto(String id, String address) {
}'
    java_file OrderMapper 'import org.mapstruct.Mapper;

@Mapper
public interface OrderMapper {

    OrderDto toDto(Order order);

    PaymentDto toDto(Payment payment);

    ShipmentDto toDto(Shipment shipment);
}'
}

# Render one tape with a new project, then remove what the editor wrote outside the project.
render_tape() {
    local tape="$1" history_copy file project_path path_name path_hash workspace

    build_project

    # The texts of the demo must not stay in the picker histories of snacks.nvim: keep a copy of the
    # history files and put them back after the render, with their times.
    history_copy="$(mktemp -d)"
    for file in "$data_dir"/snacks/*.history; do
        if [[ -f "$file" ]]; then
            cp -p "$file" "$history_copy/"
        fi
    done

    # Without the tmux variables: a window key of the editor must not reach the tmux session of this shell.
    (cd "$demo_dir" && env -u TMUX -u TMUX_PANE vhs "$tape")

    for file in "$history_copy"/*.history; do
        if [[ -f "$file" ]]; then
            cp -p "$file" "$data_dir/snacks/"
        fi
    done
    rm -rf "$history_copy"

    # State that the editor wrote for the demo folder: the session of persistence.nvim and undo files
    # (named with the path), the list of harpoon (SHA-256 of the path) and the jdtls workspace (the
    # folder name and the first 8 characters of that hash).
    project_path="$(cd "$DEMO_PROJECT" && pwd -P)"
    path_name="${project_path//\//%}"
    path_hash="$(printf '%s' "$project_path" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)"
    rm -f "$state_dir/sessions/$path_name.vim" "$state_dir/undo/$path_name%"* "$data_dir/harpoon/$path_hash.json"

    # jdtls writes its workspace while it stops: wait for its process, then remove the folder.
    workspace="jdtls/acme-shop-${path_hash:0:8}"
    for _ in {1..30}; do
        pgrep -f "$workspace" >/dev/null || break
        sleep 1
    done
    rm -rf "${cache_dir:?}/$workspace"
}

if [[ $# -gt 0 ]]; then
    tapes=("$@")
else
    tapes=()
    for file in "$demo_dir"/*.tape; do
        tapes+=("$(basename "$file")")
    done
fi

for tape in "${tapes[@]}"; do
    render_tape "$tape"
done

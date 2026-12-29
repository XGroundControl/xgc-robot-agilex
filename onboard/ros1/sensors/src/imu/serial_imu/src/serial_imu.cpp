// SPDX-License-Identifier: LicenseRef-XGC-NonCommercial-1.0
#include "hi226.hpp"
#include <algorithm>
#include <exception>
#include <ros/ros.h>
#include <sensor_msgs/Imu.h>
#include <serial/serial.h>

namespace {
sensor_msgs::Imu message(const hi226::Reading& data) {
    sensor_msgs::Imu out;
    out.header.frame_id = "imu_link";
    out.header.stamp = ros::Time::now();
    if (data.attitude) {
        out.orientation.w = data.quaternion_wxyz[0];
        out.orientation.x = data.quaternion_wxyz[1];
        out.orientation.y = data.quaternion_wxyz[2];
        out.orientation.z = data.quaternion_wxyz[3];
    } else {
        out.orientation_covariance[0] = -1;
    }
    if (data.rate) {
        constexpr double radians = 0.01745329;
        out.angular_velocity.x = radians * data.rate_dps[0];
        out.angular_velocity.y = radians * data.rate_dps[1];
        out.angular_velocity.z = radians * data.rate_dps[2];
    } else {
        out.angular_velocity_covariance[0] = -1;
    }
    if (data.acceleration) {
        constexpr double gravity = 9.8;
        out.linear_acceleration.x = gravity * data.acceleration_g[0];
        out.linear_acceleration.y = gravity * data.acceleration_g[1];
        out.linear_acceleration.z = gravity * data.acceleration_g[2];
    } else {
        out.linear_acceleration_covariance[0] = -1;
    }
    return out;
}
}  // namespace

int main(int argc, char** argv) {
    ros::init(argc, argv, "serial_imu");
    ros::NodeHandle node;
    auto output = node.advertise<sensor_msgs::Imu>("imu/data_raw", 200);
    try {
        serial::Serial port("/dev/imu", 115200, serial::Timeout::simpleTimeout(20));
        if (!port.isOpen()) {
            ROS_ERROR("HI226 port /dev/imu could not be opened");
            return 1;
        }
        hi226::Reader reader;
        std::array<hi226::Byte, 1024> chunk;
        while (ros::ok()) {
            if (port.waitReadable()) {
                const auto size = std::min(port.available(), chunk.size());
                if (size) {
                    const auto n = port.read(chunk.data(), size);
                    reader.feed(chunk.data(), n, [&](const hi226::Reading& sample) {
                        output.publish(message(sample));
                    });
                }
            }
            ros::spinOnce();
        }
    } catch (const std::exception& exc) {
        ROS_ERROR_STREAM("HI226 serial stream failed: " << exc.what());
        return 1;
    }
    return 0;
}

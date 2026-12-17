/*
 *  Copyright 2014 Alexey Andreev.
 *
 *  Licensed under the Apache License, Version 2.0 (the "License");
 *  you may not use this file except in compliance with the License.
 *  You may obtain a copy of the License at
 *
 *       http://www.apache.org/licenses/LICENSE-2.0
 *
 *  Unless required by applicable law or agreed to in writing, software
 *  distributed under the License is distributed on an "AS IS" BASIS,
 *  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 *  See the License for the specific language governing permissions and
 *  limitations under the License.
 */

package java.lang;

public class AssertionError extends Error {
    private static final long serialVersionUID = -4113942229209340013L;

    public AssertionError() {
        super();
    }

    public AssertionError(String message, Throwable cause) {
        super(message, cause);
    }

    public AssertionError(Object message) {
        super(String.valueOf(message));
        if (message instanceof Throwable throwable) initCause(throwable);
    }

    public AssertionError(boolean message) {
        super(String.valueOf(message));
    }

    public AssertionError(int message) {
        super(String.valueOf(message));
    }

    public AssertionError(char message) {
        super(String.valueOf(message));
    }

    public AssertionError(long message) {
        super(String.valueOf(message));
    }

    public AssertionError(float message) {
        super(String.valueOf(message));
    }

    public AssertionError(double message) {
        super(String.valueOf(message));
    }
}
